// SPDX-License-Identifier: GPL-3.0-or-later

package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/blacktop/go-plist"
)

type cameraLens struct {
	Width, Height                       int
	PixelSize, FocalLength, LensFNumber *float64
	HasAutoFocus                        *bool
}

const cameraProfile = "System/Library/PrivateFrameworks/CMCapture.framework/D27/AVCaptureSession.plist"

func cameraCmd(args []string) error {
	if len(args) != 3 {
		return fmt.Errorf("camera needs ROOT PROVIDER CAPABILITIES.json")
	}
	var lenses map[string]cameraLens
	inventory, err := os.ReadFile(args[2])
	if err != nil {
		return err
	}
	if err := json.Unmarshal(inventory, &lenses); err != nil {
		return err
	}
	for name, lens := range lenses {
		if (name != "Front Camera" && name != "Back Camera" && name != "Back Ultra Wide Camera") ||
			lens.Width <= 0 || lens.Height <= 0 ||
			lens.Width > 4096 || lens.Height > 4096 || lens.Width*lens.Height > 4096*3072 || (lens.Width|lens.Height)&1 != 0 {
			return fmt.Errorf("unsupported camera %q geometry %dx%d", name, lens.Width, lens.Height)
		}
	}
	root := args[0]
	path := filepath.Join(root, cameraProfile)
	original := path + ".idroid-original"
	source, err := os.ReadFile(original)
	if os.IsNotExist(err) {
		source, err = os.ReadFile(path)
		if err == nil {
			err = writeFileAtomic(original, source)
		}
	}
	if err != nil {
		return err
	}
	profile, err := configureCameraProfile(source, lenses)
	if err != nil {
		return err
	}
	module, err := os.ReadFile(args[1])
	if err != nil {
		return err
	}
	if len(module) == 0 {
		return fmt.Errorf("empty camera provider")
	}
	target := filepath.Join(root, "System/Library/MediaCapture/ISP.mediacapture")
	if err = os.MkdirAll(filepath.Dir(target), 0755); err != nil {
		return err
	}
	if err = writeCameraFile(target, module); err != nil {
		return err
	}
	if err = writeCameraFile(path, profile); err != nil {
		return err
	}
	if err = defaultCameraEncoding(root); err != nil {
		return err
	}
	return publishCameraServices(filepath.Join(root, registryDir, registryFile))
}

func configureCameraProfile(source []byte, lenses map[string]cameraLens) ([]byte, error) {
	var profile map[string]any
	if _, err := plist.Unmarshal(source, &profile); err != nil {
		return nil, err
	}
	devices, _ := profile["AVCaptureDevices"].([]any)
	byName := map[string]map[string]any{}
	for _, entry := range devices {
		if d, ok := entry.(map[string]any); ok {
			if name, ok := d["uniqueName"].(string); ok {
				byName[name] = d
			}
		}
	}
	presetKeys := func(device map[string]any) map[string]any {
		multi, _ := device["MultiStream"].(map[string]any)
		if p, _ := multi["AVCaptureSessionPresets"].(map[string]any); len(p) > 0 {
			return p
		}
		if baseName, _ := device["baseCaptureDeviceUniqueName"].(string); baseName != "" {
			if base, ok := byName[baseName]; ok {
				bm, _ := base["MultiStream"].(map[string]any)
				if p, _ := bm["AVCaptureSessionPresets"].(map[string]any); len(p) > 0 {
					return p
				}
			}
		}
		return nil
	}

	var active []any
	configured := 0
	var backFormats map[string]any
	var backPresets map[string]any
	for _, entry := range devices {
		device, _ := entry.(map[string]any)
		name, _ := device["uniqueName"].(string)
		lens, ok := lenses[name]
		if !ok {
			continue
		}
		tmpl := presetKeys(device)
		if len(tmpl) == 0 {
			return nil, fmt.Errorf("%s has no D27 session presets", name)
		}
		// Keep the D27 format capabilities, variants, and feature flags intact. Only
		// rewrite dimensions and stream mapping so the software provider's one Photo
		// stream describes the actual Android sensor and full-resolution StillImage.
		multi, _ := device["MultiStream"].(map[string]any)
		originalFormats, _ := multi["AVCaptureDeviceFormats"].(map[string]any)
		if len(originalFormats) == 0 {
			return nil, fmt.Errorf("%s has no D27 device formats", name)
		}
		formatSpecs := []struct {
			name          string
			width, height int
		}{
			{"Common", 0, 0},
			{"12MP", lens.Width, lens.Height},
			{"1080p30", 1920, 1080},
			{"720p30", 1280, 720},
		}
		formats := make(map[string]any, len(formatSpecs))
		for _, spec := range formatSpecs {
			original, exists := originalFormats[spec.name]
			if !exists {
				return nil, fmt.Errorf("%s is missing shared D27 format %q", name, spec.name)
			}
			metadata, ok := original.(map[string]any)
			if !ok {
				return nil, fmt.Errorf("%s format %q is not a dictionary", name, spec.name)
			}
			format := make(map[string]any, len(metadata)+5)
			for key, value := range metadata {
				format[key] = value
			}
			if spec.name != "Common" {
				format["Width"] = spec.width
				format["Height"] = spec.height
				format["CaptureStreamFormat"] = "Photo"
				format["MaxFrameRateOverride"] = 30
				format["MultiCamSupported"] = true
			}
			formats[spec.name] = format
		}
		presets := make(map[string]any, len(tmpl))
		for p := range tmpl {
			if p == "Common" {
				presets[p] = map[string]any{}
				continue
			}
			f := "720p30"
			switch {
			case strings.Contains(p, "Photo"):
				f = "12MP"
			case strings.Contains(p, "1920x1080"), strings.Contains(p, "3840x2160"), strings.Contains(p, "High"):
				f = "1080p30"
			}
			presets[p] = map[string]any{"DeviceFormat": f, "MinFrameRate": 15, "MaxFrameRate": 30}
		}
		device["stillImageNoiseReductionAndFusionScheme"] = 0
		// Preserve root-level D27 metadata such as DepthDataFormats and any other
		// format companions while replacing the parts owned by the Android provider.
		newMulti := make(map[string]any, len(multi)+2)
		for key, value := range multi {
			newMulti[key] = value
		}
		newMulti["AVCaptureSessionPresets"] = presets
		newMulti["AVCaptureDeviceFormats"] = formats
		newMulti["FigCaptureStreamFormats"] = map[string]any{
			"Photo": map[string]any{"SensorWidth": lens.Width, "SensorHeight": lens.Height, "MaxFrameRate": 30},
		}
		device["MultiStream"] = newMulti
		if lens.HasAutoFocus != nil {
			device["hasAutoFocus"] = *lens.HasAutoFocus
			if !*lens.HasAutoFocus {
				device["smoothAutoFocusSupported"] = false
			}
		}
		props := map[string]any{}
		for key, value := range map[string]*float64{"PixelSize": lens.PixelSize, "FocalLength": lens.FocalLength, "LensFNumber": lens.LensFNumber} {
			if value != nil {
				props[key] = *value
			}
		}
		device["iDroidLensProperties"] = props
		if name == "Back Camera" {
			backFormats = formats
			backPresets = presets
		}
		active = append(active, device)
		configured++
	}
	if configured == 0 || configured != len(lenses) {
		return nil, fmt.Errorf("no matching D27 profile for the available lenses")
	}
	// The virtual D27 dual-wide format is metadata for a pair of physical streams.
	// Keep the device's original format capabilities/depth formats rather than replacing
	// them with empty dictionaries: CMCapture uses this information when it resolves the
	// virtual device's default active format.
	if back, hasBack := lenses["Back Camera"]; hasBack {
		if uw, hasUW := lenses["Back Ultra Wide Camera"]; hasUW {
			if dual, ok := byName["Back Dual Wide Camera"]; ok {
				multi, _ := dual["MultiStream"].(map[string]any)
				if multi == nil {
					return nil, fmt.Errorf("Back Dual Wide Camera has no D27 MultiStream metadata")
				}
				originalFormats, _ := multi["AVCaptureDeviceFormats"].(map[string]any)
				if len(originalFormats) == 0 {
					return nil, fmt.Errorf("Back Dual Wide Camera has no D27 device formats")
				}
				dualFormats := make(map[string]any, len(backFormats))
				for name := range backFormats {
					format, exists := originalFormats[name]
					if !exists {
						if name == "Common" {
							dualFormats[name] = map[string]any{}
							continue
						}
						return nil, fmt.Errorf("Back Dual Wide Camera is missing shared D27 format %q", name)
					}
					metadata, ok := format.(map[string]any)
					if !ok {
						return nil, fmt.Errorf("Back Dual Wide Camera format %q is not a dictionary", name)
					}
					if name == "12MP" {
						metadata["MultiCamSupported"] = true
						metadata["WideAsStatsMasterEnabled"] = true
						metadata["SpatialOverCaptureSupported"] = true
					}
					dualFormats[name] = metadata
				}
				// Preserve DepthDataFormats and any other D27 MultiStream metadata.
				multi["AVCaptureDeviceFormats"] = dualFormats
				if len(backPresets) > 0 {
					multi["AVCaptureSessionPresets"] = backPresets
				}
				dual["MultiStream"] = multi
				if cals, ok := dual["synchronizedStreamsBaseZoomFactorCalibrations"].(map[string]any); ok {
					if m, ok := cals["PortTypeBack"].(map[string]any); ok {
						m["referenceSensorReadoutWidth"] = back.Width
					}
					if m, ok := cals["PortTypeBackSuperWide"].(map[string]any); ok {
						m["referenceSensorReadoutWidth"] = uw.Width
					}
				}
				delete(dual, "stillImageDepthDataType")
				active = append(active, dual)
			}
		}
	}
	profile["AVCaptureDevices"] = active
	// Trim the firmware's large initial camera memory pools and turn off Apple-ISP/Neural
	// effects (Portrait blur/lighting, SemanticRendering, SoftISP, SmartCamera) that the
	// Camera2 NV12 passthrough never uses, so cameracaptured fits alongside iOS on 8 GB
	// phones without pinning hundreds of megabytes or prewarming unused compute shaders.
	if common, ok := profile["AVCaptureDeviceCommonSettings"].(map[string]any); ok {
		if _, ok := common["initialMemoryPoolSizeDistributionsMB"].(map[string]any); ok {
			common["initialMemoryPoolSizeDistributionsMB"] = map[string]any{
				"Default": 8, "RealTime": 24, "WriteCombine": 4,
			}
		}
		for _, k := range []string{
			"BackgroundBlurSupported", "BackgroundReplacementSupported",
			"ReactionEffectsSupported", "StudioLightingSupported",
			"smartCameraSupported", "softISPSupported",
			"livePhotoVitalityScoringSupported", "objectDetectionSupported",
			"faceTrackingSupported",
		} {
			if _, ok := common[k]; ok {
				common[k] = false
			}
		}
		if _, ok := common["SemanticRenderingVersion"]; ok {
			common["SemanticRenderingVersion"] = 0
		}
	}
	return plist.Marshal(profile, plist.BinaryFormat)
}

func writeCameraFile(path string, data []byte) error {
	old, err := os.ReadFile(path)
	if err == nil && bytes.Equal(old, data) {
		return nil
	}
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	return writeFileAtomic(path, data)
}

// The D27 software capture path can encode JPEG. Only seed the default when
// the guest user has not already selected a capture format.
func defaultCameraEncoding(root string) error {
	path := filepath.Join(root, "private/var/mobile/Library/Preferences/com.apple.camera.plist")
	prefs := map[string]any{}
	raw, err := os.ReadFile(path)
	if err == nil {
		if _, err = plist.Unmarshal(raw, &prefs); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	if _, ok := prefs["CAMUserPreferenceCaptureEncodingBehavior"]; ok {
		return nil
	}
	prefs["CAMUserPreferenceCaptureEncodingBehavior"] = 1
	// CameraUI otherwise migrates Most Compatible back to High Efficiency
	// on first launch, requesting a file type the software encoder lacks.
	prefs["CAMUserPreferenceDidPerformSpatialOverCaptureHighEfficiencyUpgrade"] = true
	out, err := plist.Marshal(prefs, plist.BinaryFormat)
	if err != nil {
		return err
	}
	if err = os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		return err
	}
	return writeFileAtomic(path, out)
}

func publishCameraServices(path string) error {
	tree, err := readRegistry(path)
	if err != nil {
		return err
	}
	_, children, _ := registryNodes(tree)
	for _, child := range children {
		platform, services, _ := registryNodes(child)
		class, _ := platform.get("class")
		if class != vStr("AppleARMPE") {
			continue
		}
		ids := &ids{maxRegistryID(tree) + 1}
		for _, s := range cameraServices(ids) {
			idx := -1
			for i, entry := range services {
				node, _, _ := registryNodes(entry)
				cls, _ := node.get("class")
				if cls == vStr(s.class) {
					id, _ := node.get("id")
					v, ok := id.(vNum)
					if !ok {
						return fmt.Errorf("invalid %s service ID", s.class)
					}
					s.id = uint64(v)
					idx = i
					break
				}
			}
			if idx < 0 {
				services = append(services, nodeValue(s))
			} else {
				services[idx] = nodeValue(s)
			}
		}
		platform.set("children", services)
		return writeCameraFile(path, serializeRegistry(tree))
	}
	return fmt.Errorf("camera registry has no AppleARMPE")
}
