import 'package:flutter_scene/scene.dart';

/// Pictures laid on the ground, the road and long walls, which are mostly
/// seen at a flat angle. Reading them sharply there takes up to eight looks
/// for each one, several times over in every pixel of the ground.
abstract final class Slant {
  // Weakly: the photograph of a square of ground goes when the square does.
  static final _pictures = <WeakReference<Texture2D>>[];
  static int _looks = 8;

  static Texture2D add(Texture2D picture) {
    _pictures
      ..removeWhere((p) => p.target == null)
      ..add(WeakReference(picture));
    picture.sampledSampler.maxAnisotropy = _looks;
    return picture;
  }

  /// At least two: the engine only passes on a number above one, so one
  /// would leave the last in place.
  static set looks(int value) {
    if (value == _looks) return;
    _looks = value;
    for (final picture in _pictures) {
      picture.target?.sampledSampler.maxAnisotropy = value;
    }
  }
}
