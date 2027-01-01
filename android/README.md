# OpenVision for Android (early test)

This is a trial, not a usable app yet. It connects to Meta glasses, takes one photo and shows it.
There is no AI, voice or wake word. The iPhone app is in the rest of this repository.

## What you need

- Windows, Mac or Linux with [Android Studio](https://developer.android.com/studio)
- For real glasses: a phone with Android 10 or later, the Meta AI app, and Developer Mode turned
  on in it. Meta requires a verified developer account for Developer Mode.
- No glasses? An emulator or any Android 10+ phone works with simulated glasses.

## Try it

1. Open the `android` folder in Android Studio and press **Run**.
2. Allow **Nearby devices** when asked.
3. Tap **Connect glasses**, or **Use simulated glasses**.
4. Tap **Take a photo**.

If something fails, tap **Share log** and attach the log to a GitHub issue. It contains your phone
model, Android version and connection events. It doesn't contain photos or your glasses' name.

To use your own app from Meta's Wearables Developer Center instead of Developer Mode, add
`mwdat_application_id` and `mwdat_client_token` to `android/local.properties`, which is not
committed.

## Tests

```bash
./gradlew testDebugUnitTest          # no device needed
./gradlew connectedDebugAndroidTest  # needs a running emulator or phone
```

The second command runs the app against Meta's simulated glasses. It can't check Bluetooth, the
real camera or the connection through the Meta AI app. Those need a phone and glasses.
