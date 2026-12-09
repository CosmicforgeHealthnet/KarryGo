# Taxi provider app — run against the live staging backend.
#
# Usage (from apps/taxi_provider):
#   make run          # flutter run on the default/selected device against staging
#   make run-release  # same config, release build
#   make build-apk    # release APK
#
# Only TAXI_API_BASE_URL is needed — wallet, support and referral URLs are
# derived from it automatically by TaxiProviderConfig.siblingBaseUrl.

GATEWAY := https://api-gateway.staging.karryam.com

DEFINES := \
	--dart-define=TAXI_API_BASE_URL=$(GATEWAY)/api/v1/taxi

.PHONY: run run-staging run-release build-apk

run: run-staging

run-staging:
	flutter run $(DEFINES)

run-release:
	flutter run --release $(DEFINES)

build-apk:
	flutter build apk --release $(DEFINES)
