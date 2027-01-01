import 'package:flutter_scene/scene.dart';

import 'frame_pace.dart';
import '../core/contracts.dart';
import '../world/slant.dart';
import 'game.dart';

/// For measuring what each part of the picture costs. `?trial=` takes a list
/// such as `level:low;off:shadows,plants;scale:.5`, and tool/cost.mjs changes
/// it while the game runs, so that every case sees the same place.
class Trial {
  Trial(String asked) {
    change(asked);
  }

  String _asked = '';
  Map<String, String> _ask = const {};
  Set<String> _off = const {};
  Skybox? _sky;

  void change(String asked) {
    if (asked == _asked) return;
    _asked = asked;
    _ask = {
      for (final part in asked.split(';'))
        if (part.split(':') case [final name, final value]) name: value,
    };
    _off = {...?_ask['off']?.split(',')};
  }

  PictureStep? get level => PictureStep.values.asNameMap()[_ask['level']];
  bool get domCanvas => _ask['show'] == 'dom';

  double? _number(String name) => double.tryParse(_ask[name] ?? '');

  /// After the picture quality has been set for this frame.
  void apply(Scene scene, Game g) {
    bool on(String name) => !_off.contains(name);
    if (_number('scale') case final v?) scene.renderScale = v;
    if (AntiAliasingMode.values.asNameMap()[_ask['aa']] case final v?) {
      if (scene.antiAliasingMode != v) scene.antiAliasingMode = v;
    }
    scene.maxGpuFramesInFlight = _number('flight')?.round() ?? 3;
    if (scene.directionalLight case final sun?) {
      if (!on('shadows')) sun.castsShadow = false;
      if (!on('clouds')) sun.cloudShadowStrength = 0;
      sun.cacheStaticShadows = _ask['cache'] == '1';
      if (_number('shadow') case final v?) sun.shadowMapResolution = v.round();
      if (_number('cascades') case final v?) {
        sun.shadowCascadeCount = v.round();
      }
      if (_number('far') case final v?) {
        sun
          ..shadowMaxDistance = v
          ..shadowFadeRange = v * .24;
      }
    }
    for (final look in [
      scene.baseEnvironment,
      for (final v in scene.environmentVolumes) v.settings,
    ]) {
      if (look == null) continue;
      _sky ??= look.skybox;
      if (!on('bloom')) look.bloomEnabled = false;
      look
        ..colorGradingEnabled = on('grading')
        ..fogEnabled = on('fog')
        ..skybox = on('sky') ? _sky : null;
    }
    if (!on('blend')) g.sky.mixed = false;
    if (_ask['coarse'] case final v?) g.world.patches.coarse = v == '1';
    if (_number('detail') case final v?) g.world.groundDetail(v);
    if (_number('looks') case final v?) Slant.looks = v.round();
    if (!on('cube')) g.carView.localReflections = false;
    if (_number('bulbs') case final v?) g.lamps.most = v.round();
    g.lamps.spread = _number('spread') ?? 1;
    if (_number('hour') case final v?) g.conditions.hour = v;
    if (Weather.values.asNameMap()[_ask['weather']] case final v?) {
      g.conditions.weather = v;
    }
    if (_number('wet') case final v? when v != g.conditions.wetness) {
      g.conditions.wetness = v;
      g.sky.settle(g.conditions);
    }
    if (_number('grass') case final v?) g.world.growth.reach = v;
    if (!on('air')) g.sky.air?.enabled = false;
    if (!on('grove')) g.world.fine = false;
    for (final bed in g.world.growth.beds) {
      if (!on('plants')) {
        bed.visible = false;
      } else if (!bed.visible && _wasOff.contains('plants')) {
        bed.visible = true;
      }
    }
    for (final house in g.world.houses) {
      house.visible = on('houses');
    }
    g.world.root.visible = on('world');
    g.streets.root.visible = on('streets');
    g.trafficView.node.visible = on('traffic');
    g.carView.node.visible = on('car');
    g.marks.node.visible = on('marks');
    if (_ask['lamps'] == '1') {
      for (final lamp in g.carView.lampNodes) {
        lamp.visible = true;
      }
    }
    _wasOff = _off;
  }

  Set<String> _wasOff = const {};
}
