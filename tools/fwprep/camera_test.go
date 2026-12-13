// SPDX-License-Identifier: GPL-3.0-or-later

package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"

	"github.com/blacktop/go-plist"
)

func TestCameraInstallAndUpgrade(t *testing.T) {
	root := t.TempDir()
	profilePath := filepath.Join(root, cameraProfile)
	if err := os.MkdirAll(filepath.Dir(profilePath), 0755); err != nil {
		t.Fatal(err)
	}
	profileFormats := func() map[string]any {
		return map[string]any{
			"Common":  map[string]any{"ContentAwareAWBSupported": true},
			"12MP":    map[string]any{"SushiRawSupported": true, "DeepFusionSupported": true},
			"1080p30": map[string]any{"LowLightVideoCaptureSupported": true},
			"720p30":  map[string]any{"VideoStabilizationSupported": true},
		}
	}
	depthFormats := map[string]any{"Common": map[string]any{}, "160x120": map[string]any{}, "320x240": map[string]any{}}
	var devices []any
	for _, name := range []string{"Back Camera", "Front Camera"} {
		devices = append(devices, map[string]any{"uniqueName": name, "MultiStream": map[string]any{
			"AVCaptureSessionPresets": map[string]any{
				"Common":                          map[string]any{},
				"AVCaptureSessionPresetPhoto":     map[string]any{},
				"AVCaptureSessionPreset1920x1080": map[string]any{},
				"AVCaptureSessionPresetHigh":      map[string]any{},
				"AVCaptureSessionPreset1280x720":  map[string]any{},
			},
			"AVCaptureDeviceFormats": profileFormats(),
			"DepthDataFormats":       depthFormats,
		}})
	}
	devices = append(devices,
		map[string]any{
			"uniqueName":                  "Back Ultra Wide Camera",
			"baseCaptureDeviceUniqueName": "Back Camera",
			"MultiStream": map[string]any{
				"AVCaptureDeviceFormats": profileFormats(),
				"DepthDataFormats":       depthFormats,
			},
		},
		map[string]any{
			"uniqueName":                  "Back Dual Wide Camera",
			"baseCaptureDeviceUniqueName": "Back Camera",
			"stillImageDepthDataType":     8,
			"synchronizedStreamsBaseZoomFactorCalibrations": map[string]any{
				"PortTypeBack":          map[string]any{"referenceSensorReadoutWidth": 4032},
				"PortTypeBackSuperWide": map[string]any{"referenceSensorReadoutWidth": 4032},
			},
			"MultiStream": map[string]any{
				"AVCaptureDeviceFormats": map[string]any{
					"Common": map[string]any{},
					"12MP": map[string]any{
						"WideAsStatsMasterEnabled":    true,
						"SpatialOverCaptureSupported": true,
						"SupportedDepthDataFormats":   []any{"160x120", "320x240"},
					},
					"1080p30": map[string]any{"CinematicVideoSupported": true, "SupportedDepthDataFormats": []any{"160x90", "320x180"}},
					"720p30":  map[string]any{"SupportedDepthDataFormats": []any{"160x90", "320x180"}},
				},
				"DepthDataFormats": map[string]any{
					"Common": map[string]any{}, "160x120": map[string]any{}, "320x240": map[string]any{},
					"160x90": map[string]any{}, "320x180": map[string]any{},
				},
			},
		},
	)
	if err := writePlist(profilePath, map[string]any{
		"AVCaptureDevices": devices,
		"AVCaptureDeviceCommonSettings": map[string]any{
			"initialMemoryPoolSizeDistributionsMB": map[string]any{"Default": 100, "RealTime": 200, "WriteCombine": 50},
			"BackgroundBlurSupported":              true,
			"SemanticRenderingVersion":             3,
			"softISPSupported":                     true,
		},
	}); err != nil {
		t.Fatal(err)
	}
	tree := filepath.Join(t.TempDir(), "DeviceTree")
	if err := os.WriteFile(tree, tinyTree(), 0644); err != nil {
		t.Fatal(err)
	}
	if err := installRegistry(root, tree); err != nil {
		t.Fatal(err)
	}
	// Older local IPSW installs retain only the generated registry.
	if err := os.Remove(filepath.Join(root, registryDir, registryTree)); err != nil {
		t.Fatal(err)
	}
	module := filepath.Join(t.TempDir(), "provider")
	caps := filepath.Join(t.TempDir(), "caps.json")
	run := func(payload, inventory string) {
		t.Helper()
		if err := os.WriteFile(module, []byte(payload), 0644); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(caps, []byte(inventory), 0644); err != nil {
			t.Fatal(err)
		}
		if err := cameraCmd([]string{root, module, caps}); err != nil {
			t.Fatal(err)
		}
	}
	read := func(path string) []byte {
		t.Helper()
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	original := read(profilePath)
	rear := `{"Back Camera":{"width":4096,"height":3072}}`
	both := `{"Back Camera":{"width":4096,"height":3072},"Front Camera":{"width":3264,"height":2448}}`
	run("first", rear)
	registry := filepath.Join(root, registryDir, registryFile)
	first := read(registry)
	run("first", rear)
	if !bytes.Equal(first, read(registry)) {
		t.Fatal("second boot changed service IDs or duplicated services")
	}
	pref := filepath.Join(root, "private/var/mobile/Library/Preferences/com.apple.camera.plist")
	var defaults struct {
		CAMUserPreferenceCaptureEncodingBehavior                           int
		CAMUserPreferenceDidPerformSpatialOverCaptureHighEfficiencyUpgrade bool
	}
	if _, err := plist.Unmarshal(read(pref), &defaults); err != nil || defaults.CAMUserPreferenceCaptureEncodingBehavior != 1 || !defaults.CAMUserPreferenceDidPerformSpatialOverCaptureHighEfficiencyUpgrade {
		t.Fatalf("first-launch encoding preferences = %+v, error %v", defaults, err)
	}
	if err := writePlist(pref, map[string]any{"CAMUserPreferenceCaptureEncodingBehavior": 2, "other": true}); err != nil {
		t.Fatal(err)
	}
	chosen := read(pref)
	run("updated", both)
	if !bytes.Equal(chosen, read(pref)) {
		t.Fatal("upgrade replaced user preferences")
	}
	if !bytes.Equal(original, read(profilePath+".idroid-original")) {
		t.Fatal("upgrade replaced source profile")
	}
	if string(read(filepath.Join(root, "System/Library/MediaCapture/ISP.mediacapture"))) != "updated" {
		t.Fatal("provider was not upgraded")
	}
	var got map[string]any
	if _, err := plist.Unmarshal(read(profilePath), &got); err != nil {
		t.Fatal(err)
	}
	if len(got["AVCaptureDevices"].([]any)) != 2 {
		t.Fatal("upgrade lost the front camera")
	}
	dual := `{"Back Camera":{"width":4080,"height":3060},"Back Ultra Wide Camera":{"width":4000,"height":3000,"hasAutoFocus":false},"Front Camera":{"width":3648,"height":2736}}`
	run("updated", dual)
	if _, err := plist.Unmarshal(read(profilePath), &got); err != nil {
		t.Fatal(err)
	}
	if len(got["AVCaptureDevices"].([]any)) != 4 {
		t.Fatalf("dual-wide config expected 4 devices (incl. Back Dual Wide Camera), got %d", len(got["AVCaptureDevices"].([]any)))
	}
	byName := map[string]map[string]any{}
	for _, entry := range got["AVCaptureDevices"].([]any) {
		device := entry.(map[string]any)
		byName[device["uniqueName"].(string)] = device
	}
	backMulti := byName["Back Camera"]["MultiStream"].(map[string]any)
	backFormats := backMulti["AVCaptureDeviceFormats"].(map[string]any)
	for _, name := range []string{"12MP", "1080p30", "720p30", "Common"} {
		if _, ok := backFormats[name]; !ok {
			t.Fatalf("Back Camera missing supported format %q", name)
		}
	}
	photo := backFormats["12MP"].(map[string]any)
	if photo["CaptureStreamFormat"] != "Photo" || photo["MultiCamSupported"] != true ||
		photo["Width"] != uint64(4080) || photo["Height"] != uint64(3060) {
		t.Fatalf("Back Camera 12MP format = %#v", photo)
	}
	video := backFormats["1080p30"].(map[string]any)
	if video["Width"] != uint64(1920) || video["Height"] != uint64(1080) {
		t.Fatalf("Back Camera 1080p30 format = %#v", video)
	}
	if photo["SushiRawSupported"] != true || photo["DeepFusionSupported"] != true ||
		video["LowLightVideoCaptureSupported"] != true ||
		backMulti["DepthDataFormats"] == nil || len(backMulti["DepthDataFormats"].(map[string]any)) != 3 {
		t.Fatalf("physical D27 format capabilities or depth metadata were lost: %#v", backMulti)
	}
	presets := backMulti["AVCaptureSessionPresets"].(map[string]any)
	if presets["AVCaptureSessionPresetPhoto"].(map[string]any)["DeviceFormat"] != "12MP" ||
		presets["AVCaptureSessionPreset1920x1080"].(map[string]any)["DeviceFormat"] != "1080p30" {
		t.Fatalf("Back Camera session presets = %#v", presets)
	}

	dualMulti := byName["Back Dual Wide Camera"]["MultiStream"].(map[string]any)
	dualFormats := dualMulti["AVCaptureDeviceFormats"].(map[string]any)
	if len(dualFormats) != 4 {
		t.Fatalf("dual-wide formats = %#v", dualFormats)
	}
	dualPhoto := dualFormats["12MP"].(map[string]any)
	if dualPhoto["WideAsStatsMasterEnabled"] != true || dualPhoto["SpatialOverCaptureSupported"] != true ||
		dualPhoto["MultiCamSupported"] != true || len(dualPhoto["SupportedDepthDataFormats"].([]any)) != 2 {
		t.Fatalf("dual-wide 12MP metadata was lost: %#v", dualPhoto)
	}
	if _, ok := dualFormats["1080p30"].(map[string]any)["CinematicVideoSupported"]; !ok {
		t.Fatalf("dual-wide 1080p30 metadata was lost: %#v", dualFormats["1080p30"])
	}
	if len(dualMulti["DepthDataFormats"].(map[string]any)) != 5 {
		t.Fatalf("dual-wide depth formats were lost: %#v", dualMulti["DepthDataFormats"])
	}
	dualPresets := dualMulti["AVCaptureSessionPresets"].(map[string]any)
	if dualPresets["AVCaptureSessionPresetPhoto"].(map[string]any)["DeviceFormat"] != "12MP" {
		t.Fatalf("dual-wide photo preset = %#v", dualPresets)
	}

	common := got["AVCaptureDeviceCommonSettings"].(map[string]any)
	pools := common["initialMemoryPoolSizeDistributionsMB"].(map[string]any)
	if pools["RealTime"] != uint64(24) || common["BackgroundBlurSupported"] != false || common["SemanticRenderingVersion"] != uint64(0) {
		t.Fatalf("common camera settings not trimmed: %#v", common)
	}
	for _, class := range []string{"AppleCamera", "AppleM2ScalerCSCDriver"} {
		if !bytes.Contains(first, []byte(class)) {
			t.Fatalf("missing registry class %s", class)
		}
	}
}
