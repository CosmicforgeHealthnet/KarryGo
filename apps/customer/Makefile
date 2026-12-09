# Customer app — run against the live staging backend.
#
# Usage (from apps/customer):
#   make run          # flutter run on the default/selected device against staging
#   make run-release  # same config, release build
#
# All backend base URLs point at the public staging gateway, and the Google
# Maps key is embedded below so address autocomplete (Places) works.

GATEWAY    := https://api-gateway.staging.karryam.com
WS_GATEWAY := wss://api-gateway.staging.karryam.com
GOOGLE_MAPS_API_KEY := AIzaSyDEvRezN-psTqEQqpEHVKhfn_zXz-5Znes

DEFINES := \
	--dart-define=CUSTOMER_API_BASE_URL=$(GATEWAY)/api/v1/customer \
	--dart-define=TAXI_API_BASE_URL=$(GATEWAY)/api/v1/taxi \
	--dart-define=WALLET_API_BASE_URL=$(GATEWAY)/api/v1/payment-wallet \
	--dart-define=SUPPORT_API_BASE_URL=$(GATEWAY)/api/v1/support-disputes \
	--dart-define=HAULING_API_BASE_URL=$(GATEWAY)/api/v1/hauling \
	--dart-define=DISPATCH_API_BASE_URL=$(GATEWAY)/api/v1/customer/dispatch \
	--dart-define=COMMERCE_API_BASE_URL=$(GATEWAY)/api/v1/commerce \
	--dart-define=REFERRAL_API_BASE_URL=$(GATEWAY)/api/v1/referrals \
	--dart-define=NOTIFICATION_WS_URL=$(WS_GATEWAY)/api/v1/notifications/ws \
	--dart-define=GOOGLE_MAPS_API_KEY=$(GOOGLE_MAPS_API_KEY)

.PHONY: run run-staging run-release build-apk

run: run-staging

run-staging:
	flutter run $(DEFINES)

run-release:
	flutter run --release $(DEFINES)

build-apk:
	flutter build apk --release $(DEFINES)
