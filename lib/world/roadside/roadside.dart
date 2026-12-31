import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';

import '../../core/contracts.dart';
import '../../core/features.dart';
import '../../core/lamps.dart';
import 'bridge.dart';
import 'buildings.dart';
import '../../core/solids.dart';
import '../clearance.dart';
import 'fixtures.dart';
import 'furniture.dart';
import 'geometry.dart';
import 'house_plan.dart';
import 'house_parts.dart';
import 'placement.dart' show clearsRoad, hasBuriedWires;
import '../slant.dart';
import '../thin.dart';
import 'signs.dart';
import 'shop_courts.dart';
import 'tunnel.dart';

/// Load once, stream any number of independently removable [s0,s1) nodes.
/// The caller owns the pavement, terrain cuts and world-origin transform.
class Roadside {
  Roadside._(this._kit, this._atlas, this._facade, this.parts, this.bored)
    : _baluster = railing(_kit.concrete);
  final Furniture _kit;
  final SignAtlas _atlas;
  final FmatMaterial _facade;
  final Mesh _baluster;
  final HouseParts parts;

  /// Concrete and painted panels inside a tunnel.
  final FmatMaterial bored;
  final _shopNames = ShopNames();
  final courts = ShopCourts();

  Material get hardwareMaterial => _kit.hardware;

  /// Pass the decoded features at startup for any extra non-Latin glyphs.
  static Future<Roadside> load({RoadFeatures? features}) async {
    await Scene.initializeStaticResources();
    final labels = features == null
        ? ''
        : [
            for (final place in features.places) place.name,
            for (final bridge in features.bridges.all) bridge.name,
          ].join();
    final (concrete, hardware, bored, facade, albedo, normal, atlas) = await (
      loadFmatMaterial('assets/materials/concrete.fmat'),
      loadFmatMaterial('assets/materials/concrete.fmat'),
      loadFmatMaterial('assets/materials/concrete.fmat'),
      loadFmatMaterial('assets/materials/facade.fmat'),
      Texture2D.fromAsset('assets/world/ground/concrete_col.jpg'),
      Texture2D.fromAsset(
        'assets/world/ground/concrete_nor.jpg',
        content: TextureContent.data,
      ),
      SignAtlas.bake(letters: labels),
    ).wait;
    [albedo, normal].forEach(Slant.add);
    for (final material in [concrete, hardware, bored]) {
      material.parameters
        ..setTextureSource('concrete_col', albedo)
        ..setTextureSource('concrete_nor', normal);
    }
    final (siding, elevations, signs, parts) = await (
      Texture2D.fromAsset(
        'assets/world/siding.png',
        content: TextureContent.data,
      ),
      Texture2D.fromAsset(
        'assets/world/elevations.png',
        content: TextureContent.data,
      ),
      Texture2D.fromAsset(
        'assets/world/shop_signs.png',
        content: TextureContent.data,
      ),
      loadHouseParts(facade),
    ).wait;
    [siding, elevations].forEach(Slant.add);
    facade.parameters
      ..setTextureSource('lettering', signs)
      ..setTextureSource('siding', siding)
      ..setTextureSource('elevations', elevations);
    hardware.doubleSided = true;
    hardware.parameters.setFloat('tone', -1);
    return Roadside._(
      Furniture(concrete, hardware, await Thin.wires()),
      atlas,
      facade,
      parts,
      bored,
    );
  }

  set night(double value) =>
      _facade.parameters.setFloat('night', value.clamp(0, 1));

  /// Houses of one ground tile, near [road].
  Iterable<void> buildLots(
    Object tile,
    Iterable<HousePlan> lots,
    V3 origin,
    double Function(double x, double z) groundHeight,
    Node into, {
    void Function(HousePlan)? solid,
  }) sync* {
    final put = parts.begin(tile, origin, into);
    final fronts = <ShopCourt>[];
    yield* buildBuildings(
      lots,
      origin,
      groundHeight,
      into,
      _facade,
      put,
      names: _shopNames,
      courts: fronts,
      solid: solid,
    );
    parts.finish(tile);
    courts.prepare(tile, fronts, into, origin, groundHeight);
  }

  Iterable<void> paveShops(
    Object tile,
    WalkLift lift,
    HeightAt road,
    void Function(int, int) refresh,
  ) {
    return courts.pave(tile, _facade, lift, road, refresh);
  }

  Iterable<void> buildSection(
    RoadModel road,
    RoadFeatures features,
    double s0,
    double s1,
    V3 origin,
    double Function(double x, double z) groundHeight,
    Node into,
    Clearance clearance,
    void Function(Object, Iterable<Post>) addPosts,
    BlockMap buildings, {
    LampField? lamps,
  }) sync* {
    final a = math.max(s0, 0.0), b = math.min(s1, road.length);
    if (b <= a) return;
    final copies = Copies();
    final fixtures = Fixtures(
      road,
      features,
      a,
      b,
      ground: groundHeight,
      clearance: clearance,
    );
    yield* _kit.build(
      road,
      features,
      a,
      b,
      origin,
      groundHeight,
      into,
      copies,
      fixtures,
    );
    yield* buildSigns(
      _atlas,
      fixtures.signs,
      origin,
      groundHeight,
      into,
      copies,
      _kit.signPost,
    );
    for (final bridge in features.bridges.within(a, b)) {
      // The suspension model supplies its own deck, supports and railings.
      if (bridge.name.contains('Golden Gate')) continue;
      yield* buildBridge(
        bridge,
        road.at,
        a,
        b,
        origin,
        groundHeight,
        into,
        _kit.concrete,
        copies,
        _baluster,
      );
    }
    for (final tunnel in features.tunnels.within(a, b)) {
      yield* buildTunnel(
        tunnel,
        road,
        a,
        b,
        origin,
        into,
        _kit.concrete,
        bored,
        copies,
        _kit.light,
      );
    }
    if (features.buildings.isNotEmpty) {
      final joinery = Copies();
      yield* buildBuildings(
        features
            .buildingsIn(a, b)
            .where((h) => clearsRoad(h, road))
            .map((h) => HousePlan.legacy(h, road, features, groundHeight))
            .where(clearance.building),
        origin,
        groundHeight,
        into,
        _facade,
        (name, p, r, w, h, d, color, id) =>
            parts.place(joinery, parts.models[name]!, p, r, w, h, d, color, id),
        names: _shopNames,
        solid: (lot) => buildings.add(
          into,
          Block(lot.ring, lot.base - 1, lot.base + lot.wall + lot.rise),
        ),
      );
      final detail = Node(name: 'Legacy frontages')
        ..shadowCastingMode = ShadowCastingMode.off;
      yield* joinery.finish(detail);
      for (final child in detail.children) {
        child.shadowCastingMode = ShadowCastingMode.off;
      }
      into.add(detail);
    }
    yield* copies.finish(
      into,
      noShadow: {
        _kit.marker,
        _kit.reflector,
        _kit.signPost,
        _kit.light,
        _kit.terminal,
        _kit.steelLamp,
      },
    );
    addPosts(into, fixtures.posts);
    lamps?.add(into, [
      for (final MapEntry(key: s, value: foot) in fixtures.poles.entries)
        if (s < b)
          if (road.at(s) case final p when hasBuriedWires(p, features))
            // Under the arm of Furniture.steelLamp.
            Lamp(
              foot + p.right * (p.medianSide * 2.45) + const V3(0, 8.84, 0),
              LampKind.post,
              glows: true,
            ),
    ]);
  }
}
