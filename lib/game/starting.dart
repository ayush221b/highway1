import 'dart:async';

/// Seconds after which even a start that still moves is given up.
const longestWait = 180;

/// Milliseconds a frame may spend building the world behind the loading cover,
/// where [frame] is how long the last one took, in seconds. Nobody sees a
/// stutter there, so building gets most of the time however slow the device
/// is. A fixed few milliseconds a frame left slow phones waiting for ever.
double coveredBudget(double frame) =>
    frame.isFinite ? (frame * 600).clamp(11.0, 120.0) : 11.0;

/// What to tell someone whose drive did not start.
String startProblem(Object error) {
  if (error is TimeoutException) {
    return 'This is taking too long. Close other tabs and apps, then try again.';
  }
  final download = RegExp(
    'fetch|load failed|network|abort|missing',
    caseSensitive: false,
  );
  return download.hasMatch('$error')
      ? 'The road could not be downloaded. Check your connection, then try again.'
      : 'Something went wrong while starting. Try again. If it keeps happening, restart the browser.';
}
