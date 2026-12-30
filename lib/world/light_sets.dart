import 'package:flutter_scene/scene.dart';

/// The lighting this game uses. The build makes one lit shader of each
/// material for each set, and every draw picks the smallest that fits what
/// is lit at that moment. Without this list the shaders carry whatever the
/// engine's lights could ever do, such as shadows from point lights and three
/// other shadow filters, and the graphics chip pays for that in every pixel.
/// Each set adds a quarter of a megabyte to the download, so rain, which casts no
/// shadows, makes do with the shaders that can.
///
/// The car's paint and glass mirror what stands around them inside a box
/// (`parallaxReflection`). The engine (0.25.1) picks their shader as if they
/// had no box, so every set the car can be drawn with at High has to say it;
/// otherwise the mirrored street slides over the paint.
abstract final class LightSets {
  /// The sun and its shadows, and two skies fading into each other.
  static final day = SceneFeatures.define(const {
    SceneFeature.shadows,
    SceneFeature.environmentBlending,
    SceneFeature.parallaxReflection,
  });

  /// With headlamps, the instrument lights, or sparks.
  static final lamps = SceneFeatures.define(const {
    SceneFeature.shadows,
    SceneFeature.environmentBlending,
    SceneFeature.parallaxReflection,
    SceneFeature.punctualLights,
  });

  /// One sky at a time and no mirrors, for the lower picture levels.
  static final oneSky = SceneFeatures.define(const {SceneFeature.shadows});
  static final oneSkyLamps = SceneFeatures.define(const {
    SceneFeature.shadows,
    SceneFeature.punctualLights,
  });

  static final all = [day, lamps, oneSky, oneSkyLamps];
}
