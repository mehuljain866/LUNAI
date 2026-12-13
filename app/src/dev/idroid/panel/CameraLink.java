// SPDX-License-Identifier: GPL-3.0-or-later

package dev.idroid.panel;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.ImageFormat;
import android.hardware.camera2.*;
import android.hardware.camera2.params.OutputConfiguration;
import android.hardware.camera2.params.SessionConfiguration;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.hardware.display.DisplayManager;
import android.media.Image;
import android.media.ImageReader;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.util.DisplayMetrics;
import android.util.Log;
import android.util.Range;
import android.util.Size;
import android.util.SizeF;
import android.view.Display;
import android.view.Surface;
import java.io.Closeable;
import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executor;
import java.util.concurrent.TimeUnit;
import org.json.JSONException;
import org.json.JSONObject;

/** Foreground Android endpoint for the guest capture service's camera streams. */
final class CameraLink implements Closeable {
    static final int REQUEST = 71;
    private static final int MODE_BACK = 5;
    private static final int MODE_BACK_ULTRAWIDE = 6;
    private static final int MODE_FRONT = 7;
    private static final int CMD_STILL = 1;
    private static final int CMD_ZOOM = 2;

    enum LensRole { BACK, BACK_ULTRAWIDE, FRONT }

    private static final class LensMatch {
        final String openId;
        final String physicalId;
        final CameraCharacteristics openInfo;
        final CameraCharacteristics lensInfo;
        final Size[] sizes;
        final Size still;
        final float equivFocal;
        final String telePhysicalId;
        final float teleRatio;

        LensMatch(String openId, String physicalId, CameraCharacteristics openInfo,
                  CameraCharacteristics lensInfo, Size[] sizes, Size still,
                  float equivFocal, String telePhysicalId, float teleRatio) {
            this.openId = openId;
            this.physicalId = physicalId;
            this.openInfo = openInfo;
            this.lensInfo = lensInfo;
            this.sizes = sizes;
            this.still = still;
            this.equivFocal = equivFocal;
            this.telePhysicalId = telePhysicalId;
            this.teleRatio = teleRatio;
        }
    }

    private static final class Client {
        final LocalSocket socket;
        final LensRole role;
        LensMatch match;
        ImageReader reader;
        ImageReader stillReader;
        Integer cameraRotation;
        int copyRotation;
        boolean previewShot;
        float zoom = 1.0f;
        boolean announced;

        Client(LocalSocket socket, LensRole role) {
            this.socket = socket;
            this.role = role;
        }
    }

    private final Activity activity;
    private final HandlerThread thread = new HandlerThread("camera-frames");
    private final Handler handler;
    private final HandlerThread socketThread = new HandlerThread("camera-socket");
    private final Handler sender;
    private final Executor callbackExecutor;
    private final File path;
    private LocalSocket bound;
    private LocalServerSocket listener;
    private volatile boolean closed;

    // Synchronized on `this` to coordinate peer lifetime vs. permission callbacks.
    private Client pendingPermission;
    private Client backClient;
    private Client uwClient;
    private Client frontClient;

    // Owned exclusively by `handler`.
    private CameraDevice camera;
    private String openCameraId;
    private CameraCaptureSession session;
    private boolean sessionPinnedTele;
    private String lastLoggedActivePhysicalId;

    CameraLink(Activity activity) throws IOException {
        this.activity = activity;
        path = new File(activity.getFilesDir(), "camera.sock");
        path.delete();
        bound = new LocalSocket(LocalSocket.SOCKET_STREAM);
        bound.bind(new LocalSocketAddress(path.toString(), LocalSocketAddress.Namespace.FILESYSTEM));
        listener = new LocalServerSocket(bound.getFileDescriptor());
        thread.start();
        handler = new Handler(thread.getLooper());
        callbackExecutor = handler::post;
        socketThread.start();
        sender = new Handler(socketThread.getLooper());
        new Thread(this::serve, "camera-link").start();
    }

    private void serve() {
        while (!closed) {
            try {
                LocalSocket peer = listener.accept();
                if (closed) {
                    try { peer.close(); } catch (IOException ignored) {}
                    break;
                }
                new Thread(() -> handleClient(peer), "camera-peer").start();
            } catch (IOException e) {
                if (!closed) Log.w("iDroidCamera", "Capture listener closed", e);
            }
        }
    }

    private static LensRole roleForMode(int mode) {
        if (mode == MODE_BACK) return LensRole.BACK;
        if (mode == MODE_BACK_ULTRAWIDE) return LensRole.BACK_ULTRAWIDE;
        if (mode == MODE_FRONT) return LensRole.FRONT;
        return null;
    }

    private static void readFully(InputStream in, byte[] dst) throws IOException {
        int off = 0;
        while (off < dst.length) {
            int n = in.read(dst, off, dst.length - off);
            if (n < 0) throw new EOFException();
            off += n;
        }
    }

    private synchronized boolean isLive(Client c) {
        return !closed && c != null && (c == backClient || c == uwClient || c == frontClient);
    }

    private void handleClient(LocalSocket peer) {
        Client client = null;
        try (LocalSocket socket = peer) {
            if (socket.getPeerCredentials().getUid() != android.os.Process.myUid()) return;
            socket.setSoTimeout(5000);
            InputStream in = socket.getInputStream();
            int mode = in.read();
            LensRole role = roleForMode(mode);
            if (role == null) return;
            Log.i("iDroidCamera", "Guest opened stream mode=" + mode + " role=" + role);
            socket.setSoTimeout(0);
            client = new Client(socket, role);

            List<Client> displaced = new ArrayList<>();
            synchronized (this) {
                if (closed) return;
                if (role == LensRole.FRONT) {
                    if (frontClient != null) displaced.add(frontClient);
                    if (backClient != null) { displaced.add(backClient); backClient = null; }
                    if (uwClient != null) { displaced.add(uwClient); uwClient = null; }
                    frontClient = client;
                } else if (role == LensRole.BACK) {
                    if (frontClient != null) { displaced.add(frontClient); frontClient = null; }
                    if (backClient != null) displaced.add(backClient);
                    backClient = client;
                } else {
                    if (frontClient != null) { displaced.add(frontClient); frontClient = null; }
                    if (uwClient != null) displaced.add(uwClient);
                    uwClient = client;
                }
                pendingPermission = client;
            }
            for (Client old : displaced) disconnect(old.socket);

            Client active = client;
            activity.runOnUiThread(() -> {
                if (!isLive(active)) return;
                if (activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
                    handler.post(() -> startOrReconfigure(active));
                else activity.requestPermissions(new String[]{Manifest.permission.CAMERA}, REQUEST);
            });

            byte[] zoomBuf = new byte[4];
            for (;;) {
                int cmd = in.read();
                if (cmd < 0) break;
                if (cmd == CMD_STILL) {
                    handler.post(() -> captureStill(active));
                } else if (cmd == CMD_ZOOM) {
                    readFully(in, zoomBuf);
                    float z = ByteBuffer.wrap(zoomBuf).order(ByteOrder.LITTLE_ENDIAN).getFloat();
                    if (!Float.isNaN(z) && !Float.isInfinite(z) && z > 0.0f) {
                        Log.i("iDroidCamera", "Guest zoom request role=" + role + " value=" + z);
                        handler.post(() -> setZoom(active, z));
                    }
                }
            }
        } catch (IOException e) {
            if (!closed) Log.w("iDroidCamera", "Capture connection closed", e);
        } finally {
            if (client != null) {
                Client finishing = client;
                boolean removed = false;
                synchronized (this) {
                    if (pendingPermission == finishing) pendingPermission = null;
                    if (backClient == finishing) { backClient = null; removed = true; }
                    if (uwClient == finishing) { uwClient = null; removed = true; }
                    if (frontClient == finishing) { frontClient = null; removed = true; }
                }
                if (removed) handler.post(() -> onClientClosed(finishing));
            }
        }
    }

    void permissionResult(boolean allowed) {
        Client client;
        synchronized (this) {
            client = pendingPermission;
            pendingPermission = null;
        }
        if (client == null || !isLive(client)) return;
        if (allowed) handler.post(() -> startOrReconfigure(client));
        else disconnect(client.socket);
    }

    private static float equivFocalLength(CameraCharacteristics info) {
        float[] focal = info.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS);
        if (focal == null || focal.length == 0 || focal[0] <= 0) return 0f;
        SizeF physical = info.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE);
        if (physical != null && physical.getWidth() > 0)
            return focal[0] * 36.0f / physical.getWidth();
        return focal[0];
    }

    private static boolean hasCapability(CameraCharacteristics info, int cap) {
        int[] caps = info.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES);
        if (caps == null) return false;
        for (int c : caps) if (c == cap) return true;
        return false;
    }

    private static LensMatch[] findBackLenses(Context context, CameraManager manager) throws CameraAccessException {
        String[] ids = manager.getCameraIdList();
        String mainId = null;
        CameraCharacteristics mainInfo = null;
        Size[] mainSizes = null;
        Size mainStill = null;
        boolean mainLogical = false;

        for (String id : ids) {
            CameraCharacteristics info = manager.getCameraCharacteristics(id);
            if (!Integer.valueOf(CameraCharacteristics.LENS_FACING_BACK).equals(info.get(CameraCharacteristics.LENS_FACING)))
                continue;
            Size[] sizes = yuvSizes(info);
            if (sizes == null) continue;
            Size still = stillSize(context, info, sizes);
            if (still == null) continue;
            boolean logical = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                    hasCapability(info, CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_LOGICAL_MULTI_CAMERA);
            if (mainInfo == null || (logical && !mainLogical)) {
                mainId = id;
                mainInfo = info;
                mainSizes = sizes;
                mainStill = still;
                mainLogical = logical;
            }
        }
        if (mainInfo == null) return new LensMatch[]{null, null};

        float mainEquiv = equivFocalLength(mainInfo);
        String telePhysId = null;
        float teleRatio = 0f;
        String uwOpenId = null;
        String uwPhysId = null;
        CameraCharacteristics uwOpenInfo = null;
        CameraCharacteristics uwInfo = null;
        Size[] uwSizes = null;
        Size uwStill = null;
        float bestUwEquiv = mainEquiv > 0 ? mainEquiv * 0.75f : Float.MAX_VALUE;

        if (mainLogical && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Set<String> physIds = mainInfo.getPhysicalCameraIds();
            for (String pid : physIds) {
                try {
                    CameraCharacteristics pinfo = manager.getCameraCharacteristics(pid);
                    Size[] psizes = yuvSizes(pinfo);
                    if (psizes == null) continue;
                    Size pstill = stillSize(context, pinfo, psizes);
                    if (pstill == null) continue;
                    float eq = equivFocalLength(pinfo);
                    if (mainEquiv > 0 && eq > 0 && eq < bestUwEquiv) {
                        bestUwEquiv = eq;
                        uwOpenId = mainId;
                        uwPhysId = pid;
                        uwOpenInfo = mainInfo;
                        uwInfo = pinfo;
                        uwSizes = psizes;
                        uwStill = pstill;
                    }
                    if (mainEquiv > 0 && eq >= mainEquiv * 2.0f && (telePhysId == null || eq > teleRatio * mainEquiv)) {
                        telePhysId = pid;
                        teleRatio = eq / mainEquiv;
                    }
                } catch (IllegalArgumentException | CameraAccessException ignored) {}
            }
        }

        if (uwInfo == null) {
            for (String id : ids) {
                if (id.equals(mainId)) continue;
                CameraCharacteristics info = manager.getCameraCharacteristics(id);
                if (!Integer.valueOf(CameraCharacteristics.LENS_FACING_BACK).equals(info.get(CameraCharacteristics.LENS_FACING)))
                    continue;
                Size[] sizes = yuvSizes(info);
                if (sizes == null) continue;
                Size still = stillSize(context, info, sizes);
                if (still == null) continue;
                float eq = equivFocalLength(info);
                if (mainEquiv > 0 && eq > 0 && eq < bestUwEquiv) {
                    bestUwEquiv = eq;
                    uwOpenId = id;
                    uwPhysId = null;
                    uwOpenInfo = info;
                    uwInfo = info;
                    uwSizes = sizes;
                    uwStill = still;
                }
            }
        }

        // Pin main physical ID when concurrent physical streaming is used with the same logical ID.
        String mainPhysId = null;
        if (uwOpenId != null && uwOpenId.equals(mainId) && mainLogical && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            float bestDiff = Float.MAX_VALUE;
            for (String pid : mainInfo.getPhysicalCameraIds()) {
                if (pid.equals(uwPhysId)) continue;
                try {
                    CameraCharacteristics pinfo = manager.getCameraCharacteristics(pid);
                    float eq = equivFocalLength(pinfo);
                    float diff = Math.abs(eq - mainEquiv);
                    if (diff < bestDiff) {
                        bestDiff = diff;
                        mainPhysId = pid;
                    }
                } catch (IllegalArgumentException | CameraAccessException ignored) {}
            }
        }

        LensMatch mainMatch = new LensMatch(mainId, mainPhysId, mainInfo, mainInfo, mainSizes, mainStill,
                mainEquiv, telePhysId, teleRatio);
        LensMatch uwMatch = uwInfo == null ? null : new LensMatch(uwOpenId, uwPhysId, uwOpenInfo, uwInfo,
                uwSizes, uwStill, bestUwEquiv, null, 0f);
        return new LensMatch[]{mainMatch, uwMatch};
    }

    private static LensMatch findFrontLens(Context context, CameraManager manager) throws CameraAccessException {
        for (String id : manager.getCameraIdList()) {
            CameraCharacteristics info = manager.getCameraCharacteristics(id);
            if (!Integer.valueOf(CameraCharacteristics.LENS_FACING_FRONT).equals(info.get(CameraCharacteristics.LENS_FACING)))
                continue;
            Size[] sizes = yuvSizes(info);
            if (sizes == null) continue;
            Size still = stillSize(context, info, sizes);
            if (still == null) continue;
            return new LensMatch(id, null, info, info, sizes, still, equivFocalLength(info), null, 0f);
        }
        return null;
    }

    private static LensMatch findMatch(Context context, CameraManager manager, LensRole role) throws CameraAccessException {
        if (role == LensRole.FRONT) return findFrontLens(context, manager);
        LensMatch[] back = findBackLenses(context, manager);
        return role == LensRole.BACK ? back[0] : back[1];
    }

    private List<Client> activeClientsSnapshot() {
        List<Client> list = new ArrayList<>(2);
        synchronized (this) {
            if (frontClient != null) list.add(frontClient);
            else {
                if (backClient != null) list.add(backClient);
                if (uwClient != null) list.add(uwClient);
            }
        }
        return list;
    }

    private void startOrReconfigure(Client trigger) {
        if (!isLive(trigger)) return;
        CameraManager manager = activity.getSystemService(CameraManager.class);
        if (manager == null) { disconnect(trigger.socket); return; }
        try {
            LensMatch match = findMatch(activity, manager, trigger.role);
            if (match == null) { disconnect(trigger.socket); return; }
            trigger.match = match;

            if (match.openId.equals(openCameraId)) {
                prepareClientReaders(trigger);
                if (camera != null) reconfigureSession();
                return;
            }
            // Different physical CameraDevice needed (e.g. front vs back, or non-logical standalone UW).
            List<Client> keep = activeClientsSnapshot();
            for (Client c : keep) {
                if (c != trigger && (c.match == null || !c.match.openId.equals(match.openId)))
                    disconnect(c.socket);
            }
            releaseCamera();
            prepareClientReaders(trigger);
            openCameraDevice(match.openId);
        } catch (CameraAccessException | SecurityException | IOException e) {
            Log.w("iDroidCamera", "Cannot open requested camera", e);
            disconnect(trigger.socket);
        }
    }

    private void prepareClientReaders(Client c) throws IOException {
        if (c.reader != null) return;
        CameraCharacteristics info = c.match.lensInfo;
        Integer mount = info.get(CameraCharacteristics.SENSOR_ORIENTATION);
        int degrees = mount == null ? 0 : (mount + 270) % 360;
        Integer rotation = scalerRotation(info, degrees);
        c.cameraRotation = rotation;
        c.copyRotation = rotation != null && rotation != CaptureRequest.SCALER_ROTATE_AND_CROP_NONE ? 0 : degrees;
        OutputStream out = c.socket.getOutputStream();
        Size still = c.match.still;
        Size preview = previewSize(activity, c.match.sizes);
        if (preview == null) preview = still;
        c.previewShot = false;
        c.reader = makeReader(c, out, preview, 0);
        if (!still.equals(preview))
            c.stillReader = makeReader(c, out, still, 1);
    }

    private void openCameraDevice(String id) throws CameraAccessException, SecurityException {
        CameraManager manager = activity.getSystemService(CameraManager.class);
        if (manager == null) return;
        openCameraId = id;
        manager.openCamera(id, new CameraDevice.StateCallback() {
            @Override public void onOpened(CameraDevice device) {
                if (closed) { device.close(); return; }
                List<Client> active = activeClientsSnapshot();
                boolean needed = false;
                for (Client c : active) {
                    if (c.match != null && id.equals(c.match.openId)) { needed = true; break; }
                }
                if (!needed) { device.close(); openCameraId = null; return; }
                camera = device;
                reconfigureSession();
            }
            @Override public void onDisconnected(CameraDevice device) {
                boolean currentDevice = camera == device;
                if (currentDevice) releaseCamera();
                else device.close();
                if (currentDevice || id.equals(openCameraId)) {
                    for (Client c : activeClientsSnapshot()) {
                        if (c.match != null && id.equals(c.match.openId)) disconnect(c.socket);
                    }
                }
            }
            @Override public void onError(CameraDevice device, int error) {
                boolean currentDevice = camera == device;
                if (currentDevice) releaseCamera();
                else device.close();
                if (currentDevice || id.equals(openCameraId)) {
                    for (Client c : activeClientsSnapshot()) {
                        if (c.match != null && id.equals(c.match.openId)) disconnect(c.socket);
                    }
                }
            }
        }, handler);
    }

    private void reconfigureSession() {
        if (closed || camera == null) return;
        List<Client> active = new ArrayList<>();
        for (Client c : activeClientsSnapshot()) {
            if (c.match != null && c.match.openId.equals(openCameraId) && c.reader != null)
                active.add(c);
        }
        if (active.isEmpty()) { releaseCamera(); return; }

        boolean concurrentRear = active.size() > 1;
        boolean wantPinTele = false;
        if (!concurrentRear && active.get(0).role == LensRole.BACK) {
            Client bc = active.get(0);
            wantPinTele = bc.match.telePhysicalId != null && bc.match.teleRatio > 1.5f &&
                    bc.zoom >= Math.max(2.5f, bc.match.teleRatio - 0.1f);
        }
        sessionPinnedTele = wantPinTele;

        if (session != null) {
            session.close();
            session = null;
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                List<OutputConfiguration> configs = new ArrayList<>();
                for (Client c : active) {
                    String pid = null;
                    if (concurrentRear && c.match.physicalId != null) pid = c.match.physicalId;
                    else if (c.role == LensRole.BACK_ULTRAWIDE && c.match.physicalId != null) pid = c.match.physicalId;
                    else if (wantPinTele && c.role == LensRole.BACK) pid = c.match.telePhysicalId;
                    OutputConfiguration prevCfg = new OutputConfiguration(c.reader.getSurface());
                    if (pid != null) prevCfg.setPhysicalCameraId(pid);
                    configs.add(prevCfg);
                    if (c.stillReader != null) {
                        OutputConfiguration stillCfg = new OutputConfiguration(c.stillReader.getSurface());
                        if (pid != null) stillCfg.setPhysicalCameraId(pid);
                        configs.add(stillCfg);
                    }
                }
                SessionConfiguration sc = new SessionConfiguration(
                        SessionConfiguration.SESSION_REGULAR, configs, callbackExecutor,
                        sessionCallback(active));
                camera.createCaptureSession(sc);
            } else {
                List<Surface> targets = new ArrayList<>();
                for (Client c : active) {
                    targets.add(c.reader.getSurface());
                    if (c.stillReader != null) targets.add(c.stillReader.getSurface());
                }
                camera.createCaptureSession(targets, sessionCallback(active), handler);
            }
        } catch (CameraAccessException | IllegalStateException | IllegalArgumentException e) {
            Log.w("iDroidCamera", "Session configuration failed", e);
            handleConfigureFailure(active);
        }
    }

    private CameraCaptureSession.StateCallback sessionCallback(List<Client> active) {
        return new CameraCaptureSession.StateCallback() {
            @Override public void onConfigured(CameraCaptureSession configured) {
                if (closed || camera == null) { configured.close(); return; }
                session = configured;
                try {
                    for (Client c : active) {
                        if (!isLive(c) || c.announced) continue;
                        ImageReader still = c.stillReader != null ? c.stillReader : c.reader;
                        boolean swap = c.copyRotation == 90 || c.copyRotation == 270;
                        ByteBuffer dimensions = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN);
                        for (ImageReader src : new ImageReader[]{c.reader, still})
                            dimensions.putInt(swap ? src.getHeight() : src.getWidth())
                                      .putInt(swap ? src.getWidth() : src.getHeight());
                        c.socket.getOutputStream().write(dimensions.array());
                        c.announced = true;
                        Log.i("iDroidCamera", "Camera2 " + camera.getId() +
                              (c.match.physicalId != null ? " phys=" + c.match.physicalId : "") +
                              " role=" + c.role + " preview " + c.reader.getWidth() + "x" +
                              c.reader.getHeight() + " still " + still.getWidth() + "x" + still.getHeight() +
                              " copy rotation " + c.copyRotation);
                    }
                    applyRepeatingRequest(active);
                } catch (IOException | CameraAccessException | IllegalStateException e) {
                    Log.w("iDroidCamera", "Failed starting repeating request", e);
                    for (Client c : active) disconnect(c.socket);
                }
            }
            @Override public void onConfigureFailed(CameraCaptureSession failed) {
                if (closed) return;
                handleConfigureFailure(active);
            }
        };
    }

    private void handleConfigureFailure(List<Client> active) {
        for (Client c : active) {
            if (c.stillReader != null) {
                c.stillReader.close();
                c.stillReader = null;
                reconfigureSession();
                return;
            }
        }
        if (active.size() > 1) {
            // HAL refused concurrent physical streams; keep only the most recently connected rear client.
            disconnect(active.get(0).socket);
            return;
        }
        for (Client c : active) disconnect(c.socket);
    }

    private void applyRepeatingRequest(List<Client> active) throws CameraAccessException {
        if (session == null || camera == null || active.isEmpty()) return;
        CaptureRequest.Builder builder = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
        for (Client c : active) {
            if (c.reader != null) builder.addTarget(c.reader.getSurface());
        }
        Client primary = active.get(0);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && primary.cameraRotation != null)
            builder.set(CaptureRequest.SCALER_ROTATE_AND_CROP, primary.cameraRotation);
        if (active.size() == 1 && primary.role == LensRole.BACK &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Range<Float> range = primary.match.openInfo.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE);
            if (range != null) {
                float wanted = sessionPinnedTele
                        ? Math.max(1.0f, primary.zoom / primary.match.teleRatio)
                        : primary.zoom;
                float clamped = Math.max(range.getLower(), Math.min(range.getUpper(), wanted));
                builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, clamped);
                Log.i("iDroidCamera", "Applying Camera2 zoom requested=" + primary.zoom +
                        " ratio=" + clamped + " physicalId=" +
                        (sessionPinnedTele ? primary.match.telePhysicalId : primary.match.physicalId));
            }
        }
        session.setRepeatingRequest(builder.build(), new CameraCaptureSession.CaptureCallback() {
            @Override public void onCaptureCompleted(CameraCaptureSession captureSession,
                                                     CaptureRequest request,
                                                     TotalCaptureResult result) {
                String activeId = result.get(CaptureResult.LOGICAL_MULTI_CAMERA_ACTIVE_PHYSICAL_ID);
                String label = activeId == null ? "<logical/default>" : activeId;
                if (!label.equals(lastLoggedActivePhysicalId)) {
                    lastLoggedActivePhysicalId = label;
                    Log.i("iDroidCamera", "Camera2 active physical camera=" + label +
                            " role=" + primary.role);
                }
            }
        }, handler);
    }

    private void setZoom(Client client, float zoom) {
        if (!isLive(client) || client.role != LensRole.BACK || client.match == null) return;
        client.zoom = zoom;
        Log.i("iDroidCamera", "setZoom=" + zoom + " telePhysicalId=" +
                client.match.telePhysicalId + " teleRatio=" + client.match.teleRatio +
                " openId=" + client.match.openId + " activePhysicalId=" + client.match.physicalId);
        if (camera == null || session == null) return;
        List<Client> active = activeClientsSnapshot();
        if (active.size() != 1 || active.get(0) != client) return;
        boolean wantTele = client.match.telePhysicalId != null && client.match.teleRatio > 1.5f &&
                zoom >= Math.max(2.5f, client.match.teleRatio - 0.1f);
        if (wantTele != sessionPinnedTele) {
            reconfigureSession();
            return;
        }
        try {
            applyRepeatingRequest(active);
        } catch (CameraAccessException | IllegalStateException e) {
            Log.w("iDroidCamera", "Cannot update zoom ratio", e);
        }
    }

    private void onClientClosed(Client finishing) {
        if (finishing.reader != null) { finishing.reader.close(); finishing.reader = null; }
        if (finishing.stillReader != null) { finishing.stillReader.close(); finishing.stillReader = null; }
        List<Client> remaining = activeClientsSnapshot();
        if (remaining.isEmpty()) {
            releaseCamera();
        } else if (camera != null) {
            reconfigureSession();
        }
    }

    private static Size[] yuvSizes(CameraCharacteristics info) {
        StreamConfigurationMap map = info.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
        return map == null ? null : map.getOutputSizes(ImageFormat.YUV_420_888);
    }

    private static Size previewSize(Context context, Size[] sizes) {
        int w = 0, h = 0;
        DisplayManager dm = context.getSystemService(DisplayManager.class);
        Display display = dm == null ? null : dm.getDisplay(Display.DEFAULT_DISPLAY);
        if (display != null) {
            Display.Mode mode = display.getMode();
            w = mode.getPhysicalWidth();
            h = mode.getPhysicalHeight();
        }
        if (w <= 0 || h <= 0) {
            DisplayMetrics metrics = context.getResources().getDisplayMetrics();
            w = metrics.widthPixels;
            h = metrics.heightPixels;
        }
        if (w <= 0 || h <= 0) {
            w = 1920;
            h = 1080;
        }
        // Camera2 PREVIEW is bounded by the display and 1080p when paired with maximum YUV.
        return selectSize(sizes, Math.min(1920, Math.max(w, h)),
                          Math.min(1080, Math.min(w, h)));
    }

    private static Size stillSize(Context context, CameraCharacteristics info, Size[] sizes) {
        int[] caps = info.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES);
        if (caps != null) {
            for (int cap : caps)
                if (cap == CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_BURST_CAPTURE)
                    return selectSize(sizes, 4096, 3072);
        }
        return previewSize(context, sizes);
    }

    static Size selectSmallestSize(Size[] sizes, int maxLongSide, int maxShortSide) {
        Size best = null;
        long bestArea = Long.MAX_VALUE;
        for (Size size : sizes) {
            int w = size.getWidth(), h = size.getHeight();
            long longSide = Math.max(w, h), shortSide = Math.min(w, h);
            if (((w | h) & 1) != 0 || longSide > maxLongSide || shortSide > maxShortSide) continue;
            long area = (long) w * h;
            if (area < bestArea) {
                best = size;
                bestArea = area;
            }
        }
        return best;
    }

    // Prefer pixels that survive the guest sensor's 4:3 crop within the stream's budget.
    static Size selectSize(Size[] sizes, int maxLongSide, int maxShortSide) {
        Size best = null;
        long bestUsable = 0, bestArea = Long.MAX_VALUE;
        for (Size size : sizes) {
            int w = size.getWidth(), h = size.getHeight();
            long area = (long) w * h;
            long longSide = Math.max(w, h), shortSide = Math.min(w, h);
            if (((w | h) & 1) != 0 || longSide > maxLongSide || shortSide > maxShortSide) continue;
            long usable = Math.min(longSide, shortSide * 4 / 3) * Math.min(shortSide, longSide * 3 / 4);
            if (usable > bestUsable || (usable == bestUsable && area < bestArea)) {
                best = size;
                bestUsable = usable;
                bestArea = area;
            }
        }
        return best;
    }

    private static JSONObject lensJson(CameraCharacteristics info, Size still) throws JSONException {
        JSONObject lens = new JSONObject();
        lens.put("width", still.getWidth()).put("height", still.getHeight());
        float[] focal = info.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS);
        float[] apertures = info.get(CameraCharacteristics.LENS_INFO_AVAILABLE_APERTURES);
        SizeF physical = info.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE);
        Size pixels = info.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE);
        if (physical != null && pixels != null && pixels.getWidth() > 0)
            lens.put("PixelSize", 1000.0 * physical.getWidth() / pixels.getWidth());
        if (focal != null && focal.length > 0) lens.put("FocalLength", focal[0]);
        if (apertures != null && apertures.length > 0) lens.put("LensFNumber", apertures[0]);
        Float focus = info.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE);
        if (focus != null) lens.put("hasAutoFocus", focus > 0);
        return lens;
    }

    static JSONObject capabilities(Context context) throws CameraAccessException, JSONException {
        CameraManager manager = context.getSystemService(CameraManager.class);
        JSONObject lenses = new JSONObject();
        if (manager == null) return lenses;
        LensMatch[] back = findBackLenses(context, manager);
        if (back[0] != null) lenses.put("Back Camera", lensJson(back[0].lensInfo, back[0].still));
        if (back[1] != null) lenses.put("Back Ultra Wide Camera", lensJson(back[1].lensInfo, back[1].still));
        LensMatch front = findFrontLens(context, manager);
        if (front != null) lenses.put("Front Camera", lensJson(front.lensInfo, front.still));
        return lenses;
    }

    private static Integer scalerRotation(CameraCharacteristics info, int degrees) {
        if (degrees == 0 || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null;
        int[] modes = info.get(CameraCharacteristics.SCALER_AVAILABLE_ROTATE_AND_CROP_MODES);
        if (modes == null) return null;
        int wanted = degrees == 90 ? CaptureRequest.SCALER_ROTATE_AND_CROP_90
                : degrees == 180 ? CaptureRequest.SCALER_ROTATE_AND_CROP_180 : CaptureRequest.SCALER_ROTATE_AND_CROP_270;
        for (int mode : modes) if (mode == wanted) return mode;
        return CaptureRequest.SCALER_ROTATE_AND_CROP_NONE;
    }

    private ImageReader makeReader(Client client, OutputStream out, Size size, int tag) {
        int width = size.getWidth(), height = size.getHeight(), rotation = client.copyRotation;
        int payload = 1 + Long.BYTES;
        byte[] frame = new byte[payload + width * height * 3 / 2];
        CameraYuv yuv = new CameraYuv(width, height, rotation);
        frame[0] = (byte) tag;
        ByteBuffer header = ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN);
        int maxImages = tag == 1 ? 2 : 3;
        ImageReader images = ImageReader.newInstance(width, height, ImageFormat.YUV_420_888, maxImages);
        images.setOnImageAvailableListener(new ImageReader.OnImageAvailableListener() {
            private boolean sending;

            @Override public void onImageAvailable(ImageReader source) {
                if (!isLive(client) || (source != client.reader && source != client.stillReader)) return;
                if (sending && tag == 1) return;
                try (Image image = tag == 1 ? source.acquireNextImage() : source.acquireLatestImage()) {
                    if (image == null || sending) return;
                    header.putLong(1, image.getTimestamp());
                    Image.Plane[] planes = image.getPlanes();
                    Image.Plane y = planes[0], u = planes[1], v = planes[2];
                    yuv.copy(frame, payload,
                            y.getBuffer(), y.getRowStride(), y.getPixelStride(),
                            u.getBuffer(), u.getRowStride(), u.getPixelStride(),
                            v.getBuffer(), v.getRowStride(), v.getPixelStride());
                    if (tag == 0) {
                        frame[0] = (byte) (client.previewShot ? 1 : 0);
                        client.previewShot = false;
                    }
                }
                sending = true;
                sender.post(() -> {
                    try { out.write(frame); }
                    catch (IOException e) { disconnect(client.socket); }
                    handler.post(() -> {
                        sending = false;
                        if (tag == 1) onImageAvailable(source);
                    });
                });
            }
        }, handler);
        return images;
    }

    private void captureStill(Client client) {
        if (!isLive(client) || session == null || client.reader == null) return;
        if (client.stillReader == null) { client.previewShot = true; return; }
        try {
            CaptureRequest.Builder builder = camera.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && client.cameraRotation != null)
                builder.set(CaptureRequest.SCALER_ROTATE_AND_CROP, client.cameraRotation);
            if (client.role == LensRole.BACK && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Range<Float> range = client.match.openInfo.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE);
                if (range != null) {
                    float wanted = sessionPinnedTele
                            ? Math.max(1.0f, client.zoom / client.match.teleRatio)
                            : client.zoom;
                    float clamped = Math.max(range.getLower(), Math.min(range.getUpper(), wanted));
                    builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, clamped);
                }
            }
            builder.addTarget(client.stillReader.getSurface());
            session.capture(builder.build(), new CameraCaptureSession.CaptureCallback() {
                @Override public void onCaptureFailed(CameraCaptureSession s, CaptureRequest req,
                                                      CaptureFailure failure) {
                    disconnect(client.socket);
                }
            }, handler);
        } catch (CameraAccessException | IllegalStateException e) { disconnect(client.socket); }
    }

    private void releaseCamera() {
        if (session != null) { session.close(); session = null; }
        if (camera != null) { camera.close(); camera = null; }
        openCameraId = null;
        sessionPinnedTele = false;
        lastLoggedActivePhysicalId = null;
        synchronized (this) {
            for (Client c : new Client[]{backClient, uwClient, frontClient}) {
                if (c != null) {
                    if (c.reader != null) { c.reader.close(); c.reader = null; }
                    if (c.stillReader != null) { c.stillReader.close(); c.stillReader = null; }
                }
            }
        }
    }

    private static void disconnect(LocalSocket peer) {
        try { peer.shutdownInput(); } catch (IOException ignored) {}
        try { peer.shutdownOutput(); } catch (IOException ignored) {}
    }

    @Override public void close() {
        List<Client> all;
        synchronized (this) {
            closed = true;
            pendingPermission = null;
            all = new ArrayList<>();
            if (backClient != null) { all.add(backClient); backClient = null; }
            if (uwClient != null) { all.add(uwClient); uwClient = null; }
            if (frontClient != null) { all.add(frontClient); frontClient = null; }
        }
        for (Client c : all) disconnect(c.socket);
        try { listener.close(); } catch (IOException ignored) {}
        try { bound.close(); } catch (IOException ignored) {}
        path.delete();
        if (Thread.currentThread() == thread) {
            releaseCamera();
        } else {
            CountDownLatch released = new CountDownLatch(1);
            if (handler.post(() -> {
                try { releaseCamera(); }
                finally { released.countDown(); }
            })) {
                try { released.await(1, TimeUnit.SECONDS); }
                catch (InterruptedException e) { Thread.currentThread().interrupt(); }
            }
        }
        thread.quitSafely();
        socketThread.quitSafely();
    }
}
