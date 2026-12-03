/// What the menu's picture uploads share (an item's, a category's). The
/// server answers an upload "processing" with a job, and the page asks about
/// the job until it settles (the web's `useAssetJob`).
library;

/// How often an upload's job is asked about, and for how long (`POLL_MS`,
/// `POLL_LIMIT_MS`).
const Duration assetPollEvery = Duration(seconds: 3);
const Duration assetPollLimit = Duration(seconds: 60);

/// The largest picture an upload takes (`MAX_BYTES`): 5 MB.
const int maxPictureBytes = 5 * 1024 * 1024;

/// The type a picked file's name says it is, for a picker that did not say.
String imageMimeOf(String name) => switch (name.split('.').last.toLowerCase()) {
  'png' => 'image/png',
  'jpg' || 'jpeg' => 'image/jpeg',
  'webp' => 'image/webp',
  _ => 'application/octet-stream',
};
