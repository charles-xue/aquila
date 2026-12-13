package shared

import (
	"errors"
	"log"
	"time"

	"github.com/egoist/mygo"
	"github.com/egoist/mygo/ui"

	"tomoru/internal/core"
	"tomoru/internal/models"
	"tomoru/internal/ui/kit"
	"tomoru/locales"
)

func ChangeModelsFolder(k *core.Core, dir string) {
	opts := mygo.OpenDialogOptions{Parent: mygo.FocusedWindow(), DefaultPath: dir, Directory: true, CreateDirectories: true}
	go func() {
		dirs, err := mygo.Dialog.Open(opts)
		if err != nil {
			log.Println("models folder:", err)
		} else if len(dirs) > 0 {
			mygo.RunOnMain(func() { k.MoveModels(dirs[0]) })
		}
	}()
}

func ModelsMoveNote(c *ui.Context, mv models.Move) func() {
	switch {
	case mv.Active:
		c.After(250 * time.Millisecond)
		return func() {
			kit.OptionProgress(c, float64(mv.Done)/float64(max(mv.Total, 1)), locales.ModelsMoving(Size(mv.Done), Size(mv.Total)))
		}
	case mv.Err != nil:
		var space models.ErrNoSpace
		why := locales.ModelsMoveFailed(mv.Err.Error())
		if errors.As(mv.Err, &space) {
			why = locales.NoSpace(Size(space.Need))
		}
		return func() { kit.Warning(c, why) }
	}
	return nil
}
