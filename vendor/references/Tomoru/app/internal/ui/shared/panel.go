package shared

import "tomoru/internal/ui/kit"

var PanelsSquare = linux

func PanelRadius() int {
	if PanelsSquare {
		return kit.RadiusCard
	}
	return 0
}
