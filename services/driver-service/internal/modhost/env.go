package modhost

import (
	"errors"
	"io/fs"
	"os"

	"github.com/joho/godotenv"
)

// SharedKeys are settings every mode reads under the same name. See each
// mode's config sharedKey: in one process a mode reads its PREFIX_ copy
// first, so the modes can hold different values.
var SharedKeys = []string{
	"HANDOVER_CODE_SECRET",
	"FLEET_PARTNER_SERVICE_URL",
	"FLEET_PARTNER_SERVICE_SECRET",
	"FLEET_PARTNER_SERVICE_CALLER",
	"FLEET_PARTNER_SERVICE_TIMEOUT_SECONDS",
	"PROVIDER_ORGANIZATION_MODE_ENABLED",
}

// LoadModeEnv loads a mode's local .env file for development. Values already
// in the environment win, as with godotenv.Load. A shared key is stored under
// the mode's prefix (TAXI_FLEET_PARTNER_SERVICE_SECRET), so the three modes'
// files can each keep the value they had as separate services. A missing
// file is not an error.
func LoadModeEnv(path, prefix string) error {
	values, err := godotenv.Read(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	shared := map[string]bool{}
	for _, k := range SharedKeys {
		shared[k] = true
	}
	for key, value := range values {
		if shared[key] {
			key = prefix + "_" + key
		}
		if _, set := os.LookupEnv(key); set {
			continue
		}
		if err := os.Setenv(key, value); err != nil {
			return err
		}
	}
	return nil
}
