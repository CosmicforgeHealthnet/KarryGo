# Truck provider app — run against the live staging backend.
#
# Usage (from apps/truck_provider):
#   make run          # flutter run on the default/selected device against staging
#   make run-release  # same config, release build
#   make build-apk    # release APK

GATEWAY    := https://api-gateway.staging.karryam.com
WS_GATEWAY := wss://api-gateway.staging.karryam.com

DEFINES := \
	--dart-define=HAULING_API_BASE_URL=$(GATEWAY)/api/v1/hauling \
	--dart-define=NOTIFICATION_WS_URL=$(WS_GATEWAY)/api/v1/notifications/ws \
	--dart-define=PAYMENT_WALLET_API_BASE_URL=$(GATEWAY)/api/v1/payment-wallet \
	--dart-define=SUPPORT_API_BASE_URL=$(GATEWAY)/api/v1/support-disputes \
	--dart-define=REFERRAL_API_BASE_URL=$(GATEWAY)/api/v1/referrals

.PHONY: run run-staging run-release build-apk

run: run-staging

run-staging:
	flutter run $(DEFINES)

run-release:
	flutter run --release $(DEFINES)

build-apk:
	flutter build apk --release $(DEFINES)
