package kit

import (
	"context"
	"log"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/plugins/permissionflow"
)

const screenSettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

const accessibilitySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

func OpenScreenSettings() { mygo.Shell.OpenExternal(screenSettings) }

func GuideAccessibility() {
	go func() {
		if st, err := permissionflow.Check(permissionflow.Accessibility); err == nil && st == permissionflow.Granted {
			return
		}
		if _, err := permissionflow.Guide(context.Background(), permissionflow.Accessibility, permissionflow.GuideOptions{}); err != nil {
			log.Println("accessibility:", err)
			mygo.Shell.OpenExternal(accessibilitySettings)
		}
	}()
}

func GuideScreenRecording() {
	go func() {
		if _, err := permissionflow.Guide(context.Background(), permissionflow.ScreenRecording, permissionflow.GuideOptions{}); err != nil {
			log.Println("screen recording:", err)
			OpenScreenSettings()
		}
	}()
}
