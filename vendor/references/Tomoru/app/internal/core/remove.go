package core

import (
	"errors"
	"os"

	"tomoru/internal/models"
	"tomoru/internal/prefs"
)

func RemoveData(prefsPath string, modelDirs, dirs []string, secrets Secrets) error {
	p, err := prefs.Load(prefsPath, "")
	errs := []error{err}
	for _, e := range p.Endpoints {
		errs = append(errs, secrets.Delete(keyName(e.ID)))
	}
	for _, a := range p.APIs() {
		errs = append(errs, secrets.Delete(apiKey(a.ID)))
	}
	if p.ModelsDir != "" {
		modelDirs = append(modelDirs, p.ModelsDir)
	}
	for _, dir := range modelDirs {
		errs = append(errs, models.Remove(dir))
	}
	for _, dir := range dirs {
		errs = append(errs, os.RemoveAll(dir))
	}
	return errors.Join(errs...)
}
