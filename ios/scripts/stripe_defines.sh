# Sourced by the Runner target's "Run Script" build phase, just before Flutter
# compiles the Dart code.
#
# The Stripe publishable key is a build-time define (lib/config/app_config.dart).
# `flutter build ipa --dart-define-from-file=config/stripe.live.json` passes it,
# but Product > Archive in Xcode only reuses whatever the last flutter command
# left in Flutter/Generated.xcconfig, which may have no key: the app then builds
# fine but can't take payments.
#
# So, for Release builds without a key, read config/stripe.live.json here.
# Defines passed explicitly always win. Debug / Profile builds are never given
# the live key.

stripe_config="$SRCROOT/../config/stripe.live.json"

stripe_key_defined() {
  local define
  for define in $(printf '%s' "${DART_DEFINES:-}" | tr ',' ' '); do
    case "$(printf '%s' "$define" | base64 -d 2>/dev/null)" in
      STRIPE_PUBLISHABLE_KEY=pk_*) return 0 ;;
    esac
  done
  return 1
}

case "${CONFIGURATION:-}" in
  Release*)
    if ! stripe_key_defined && [ -f "$stripe_config" ]; then
      for name in $(plutil -convert xml1 -o - "$stripe_config" |
        sed -n 's:.*<key>\(.*\)</key>.*:\1:p'); do
        value="$(plutil -extract "$name" raw -o - "$stripe_config")"
        define="$(printf '%s=%s' "$name" "$value" | base64 | tr -d '\n')"
        DART_DEFINES="${DART_DEFINES:+$DART_DEFINES,}$define"
      done
      export DART_DEFINES
    fi

    if ! stripe_key_defined; then
      message="No Stripe publishable key: payments won't work in this build. Create config/stripe.live.json from config/stripe.example.json."
      if [ "${ACTION:-}" = "install" ]; then # Archive
        echo "error: $message"
        exit 1
      fi
      echo "warning: $message"
    fi
    ;;
esac
