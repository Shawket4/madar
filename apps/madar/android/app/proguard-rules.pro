# flutter_local_notifications keeps its own consumer rules; nothing extra
# needed today. Add app-specific keeps here if a release-only crash points
# at R8 stripping something reflective.

# usb-serial-for-android builds its drivers by reflection (getConstructor on the
# driver class). The library ships this same rule as a consumer rule; kept here
# too so a release build can never strip a driver.
-keep class com.hoho.android.usbserial.driver.* { *; }
