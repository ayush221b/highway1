/// Reusable instanced street hardware, California mast-arm signals with live
/// LED lenses, steel city lamp posts, timber coastal poles, transit shelters,
/// hydrants, road-end closures, and animated San Francisco Muni trams.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../../core/contracts.dart';
import 'street_layout.dart';
import '../../core/solids.dart';
import '../roadside/geometry.dart';
import 'cross_traffic.dart';
import 'signal_controller.dart';
import 'street_graph.dart';

/// Shared prototype meshes for all street props (instanced per tile via Copies).
class StreetPropKit {
  StreetPropKit._(this.hardware, this.signPost, this.signalMat) {
    mastSignal = _buildMastSignal();
    steelLamp = _buildSteelLamp();
    heritageLamp = _buildHeritageLamp();
    timberPole = _buildTimberPole();
    treeWell = _buildTreeWell();
    hydrantSf = _buildHydrant(sfStyle: true);
    hydrantYellow = _buildHydrant(sfStyle: false);
    bench = _buildBench();
    bin = _buildBin();
    busShelter = _buildBusShelter();
    barricade = _buildBarricade();
    endFence = _buildEndFence();
    lensDisk = _buildLensDisk();
    tramMesh = _buildMuniTram();
  }

  final Material hardware;
  final Material signalMat;
  final Material metal = PhysicallyBasedMaterial()
    ..metallicFactor = 0.65
    ..roughnessFactor = 0.38;

  /// Shared matte-metallic PBR finish for per-tile batched street props
  /// (signals, lamps, shelters, tree wells, hydrants, benches, bins, sign posts).
  final Material propMaterial = PhysicallyBasedMaterial()
    ..metallicFactor = 0.16
    ..roughnessFactor = 0.68;

  Stamp stamp(Blocks batch) =>
      (prop, pos, right, {width = 1, height = 1, depth = 1}) {
        final proto = switch (prop) {
          Prop.mastSignal => mastSignal,
          Prop.steelLamp => steelLamp,
          Prop.heritageLamp => heritageLamp,
          Prop.timberPole => timberPole,
          Prop.treeWell => treeWell,
          Prop.hydrantSf => hydrantSf,
          Prop.hydrantYellow => hydrantYellow,
          Prop.bench => bench,
          Prop.bin => bin,
          Prop.busShelter => busShelter,
          Prop.barricade => barricade,
          Prop.endFence => endFence,
        };
        batch.stamp(
          proto,
          pos,
          right,
          width: width,
          height: height,
          depth: depth,
        );
      };

  final Blocks signPost;
  late final Blocks mastSignal;
  late final Blocks steelLamp;
  late final Blocks heritageLamp;
  late final Blocks timberPole;
  late final Blocks treeWell;
  late final Blocks hydrantSf;
  late final Blocks hydrantYellow;
  late final Blocks bench;
  late final Blocks bin;
  late final Blocks busShelter;
  late final Blocks barricade;
  late final Blocks endFence;
  late final MeshGeometry lensDisk;
  late final Mesh tramMesh;

  static StreetPropKit create({
    required Material hardware,
    required FmatMaterial signalLight,
  }) {
    final pb = Blocks(painted: true);
    pb.color = linearColor(0x889094);
    pb.box(0, 0, 0, 0.075, 1.0, 0.075);
    return StreetPropKit._(hardware, pb, signalLight);
  }

  /// California mast-arm traffic signal:
  /// Local +X runs OUT along the mast arm over the travel lanes;
  /// local -Z faces approaching traffic (the signal lenses face -Z and +Z).
  Blocks _buildMastSignal() {
    final m = Blocks(painted: true, capacity: 1024);
    // Galvanized steel pole base & tapered upright shaft (6.6 m tall).
    m.color = linearColor(0x9ca4a8);
    m.box(0, 0.08, 0, 0.42, 0.18, 0.42);
    m.box(0, 0.18, 0, 0.30, 6.45, 0.30, flare: 1.18);
    // Cantilevered tapered horizontal mast arm extending 7.6 m along +X at y=6.0.
    m.beam(
      const V3(0.05, 5.88, 0),
      const V3(7.6, 6.18, 0),
      const V3(0, 0, 1),
      const V3(0, 0, 1),
      0.11,
      -0.11,
      0.11,
      endHalf: 0.065,
      endLow: -0.065,
      endHigh: 0.065,
    );
    // Luminaire extension arm curving up to 8.4 m (standard Caltrans Type 19).
    m.beam(
      const V3(0, 6.5, 0),
      const V3(2.2, 8.2, 0),
      const V3(0, 0, 1),
      const V3(0, 0, 1),
      0.06,
      -0.06,
      0.06,
      endHalf: 0.045,
      endLow: -0.045,
      endHigh: 0.045,
    );
    m.color = linearColor(0x6c7276);
    m.box(2.3, 8.15, 0, 0.62, 0.12, 0.28);

    // Two 3-section signal heads on the mast arm (at x=3.4 and x=6.8)
    // plus a near-side vertical head on the pole (at x=0.30, y=3.25).
    // Note: Blocks.box takes bottom-center y, so backplate spans [y, y+1.28]
    // and the 3 visor centers sit at y+0.96 (red), y+0.63 (yellow), y+0.30 (green).
    void addHead(double x, double y, double z) {
      // Dark charcoal rear backplate (so backs of signals never look bright yellow)
      // with thin California retroreflective yellow border ONLY on the front face.
      m.color = linearColor(0x181b1e);
      m.box(x, y, z + 0.015, 0.64, 1.28, 0.032);
      m.color = linearColor(0xe3b919);
      m.box(x, y, z - 0.012, 0.64, 1.28, 0.020);
      m.color = linearColor(0x141618);
      m.box(x, y + 0.035, z - 0.026, 0.55, 1.21, 0.024);
      // Signal body (Caltrans dark olive-green / charcoal housing).
      m.color = linearColor(0x283529);
      m.box(x, y + 0.09, z - 0.13, 0.38, 1.10, 0.24);
      // Three hooded sun visors (top red, mid yellow, bottom green) kept shallow
      // on the sides so bright LED lenses stay unobstructed at wide angles.
      m.color = linearColor(0x141618);
      for (final dy in const [0.96, 0.63, 0.30]) {
        m.box(x, y + dy + 0.15, z - 0.30, 0.34, 0.035, 0.22);
        m.box(x - 0.16, y + dy - 0.04, z - 0.23, 0.028, 0.20, 0.12);
        m.box(x + 0.16, y + dy - 0.04, z - 0.23, 0.028, 0.20, 0.12);
      }
    }

    addHead(3.4, 5.15, 0.0);
    addHead(6.8, 5.25, 0.0);
    addHead(0.30, 3.25, -0.18);

    // Two slim steel sign-mounting brackets rising above the mast arm at x=4.4 & 5.8.
    m.color = linearColor(0x6d747a);
    for (final bx in const [4.45, 5.75]) {
      m.box(bx, 6.04, 0.0, 0.06, 0.42, 0.06);
    }

    // Pedestrian signal box on pole at 2.45 m.
    m.color = linearColor(0x242829);
    m.box(0.24, 2.45, 0.0, 0.26, 0.34, 0.22);
    return m;
  }

  /// San Francisco steel street lamp post (19th Avenue / Sunset Blvd style):
  /// Dark fluted/galvanized steel shaft with graceful curved cobrahead arm.
  Blocks _buildSteelLamp() {
    final m = Blocks(painted: true, capacity: 512);
    // Cast base pedestal + tapered steel shaft (8.6 m).
    m.color = linearColor(0x525a5f);
    m.box(0, 0.0, 0, 0.36, 0.55, 0.36, flare: 1.22);
    m.color = linearColor(0x6d757a);
    const segs = 8;
    for (var i = 0; i < segs; i++) {
      final a0 = i * 2 * math.pi / segs;
      final a1 = (i + 1) * 2 * math.pi / segs;
      final b0 = V3(math.cos(a0) * 0.11, 0.52, math.sin(a0) * 0.11);
      final b1 = V3(math.cos(a1) * 0.11, 0.52, math.sin(a1) * 0.11);
      final t0 = V3(math.cos(a0) * 0.068, 8.45, math.sin(a0) * 0.068);
      final t1 = V3(math.cos(a1) * 0.068, 8.45, math.sin(a1) * 0.068);
      m.quad(b0, b1, t1, t0);
    }
    // Curved bracket arm reaching 2.1 m over the street (+X).
    const pts = [
      V3(0.0, 8.15, 0),
      V3(0.55, 8.65, 0),
      V3(1.35, 8.88, 0),
      V3(2.15, 8.92, 0),
    ];
    for (var i = 0; i < pts.length - 1; i++) {
      m.beam(
        pts[i],
        pts[i + 1],
        const V3(0, 0, 1),
        const V3(0, 0, 1),
        0.042,
        -0.042,
        0.042,
      );
    }
    // Cobrahead luminaire hood.
    m.color = linearColor(0x7c8388);
    m.box(2.25, 8.88, 0, 0.68, 0.13, 0.30, flare: 1.12);
    return m;
  }

  /// Old-style California coastal downtown heritage lamp post (Half Moon Bay
  /// Main Street & Carmel Ocean Ave): dark fluted cast-iron column with
  /// decorative pedestal, scrolled arm, and warm acorn glass lantern.
  Blocks _buildHeritageLamp() {
    final m = Blocks(painted: true, capacity: 512);
    // Stepped cast-iron dark-green/black pedestal base.
    m.color = linearColor(0x1e2622);
    m.box(0, 0.0, 0, 0.42, 0.22, 0.42, flare: 1.12);
    m.box(0, 0.22, 0, 0.30, 0.68, 0.30, flare: 1.24);
    m.box(0, 0.88, 0, 0.26, 0.10, 0.26);
    // Fluted slender cast-iron shaft (4.4 m tall).
    m.color = linearColor(0x232d27);
    const n = 8;
    for (var i = 0; i < n; i++) {
      final a0 = i * 2 * math.pi / n, a1 = (i + 1) * 2 * math.pi / n;
      m.quad(
        V3(math.cos(a0) * 0.095, 0.96, math.sin(a0) * 0.095),
        V3(math.cos(a1) * 0.095, 0.96, math.sin(a1) * 0.095),
        V3(math.cos(a1) * 0.068, 4.45, math.sin(a1) * 0.068),
        V3(math.cos(a0) * 0.068, 4.45, math.sin(a0) * 0.068),
      );
    }
    // Decorative collar & scrolled cross-bar + shepherd arm.
    m.box(0, 4.38, 0, 0.22, 0.12, 0.22);
    m.box(0, 3.88, 0, 0.62, 0.06, 0.06);
    m.beam(
      const V3(0, 4.25, 0),
      const V3(0.52, 4.65, 0),
      const V3(0, 0, 1),
      const V3(0, 0, 1),
      0.035,
      -0.035,
      0.035,
    );
    // Vintage warm frosted-glass acorn lantern globe & finial cap on top + arm.
    for (final (lx, ly) in const [(0.0, 4.50), (0.52, 4.66)]) {
      m.color = linearColor(0xede4c8);
      m.box(lx, ly, 0, 0.30, 0.42, 0.30, flare: 0.82);
      m.color = linearColor(0x1b221e);
      m.box(lx, ly + 0.41, 0, 0.36, 0.10, 0.36, flare: 1.4);
      m.box(lx, ly + 0.51, 0, 0.07, 0.16, 0.07, flare: 1.8);
    }
    return m;
  }

  Blocks _buildTreeWell() {
    final m = Blocks(painted: true, capacity: 32);
    m.color = linearColor(0x3a3228);
    m.box(0, 0.0, 0, 1.25, 0.04, 1.25);
    return m;
  }

  /// Coastal timber utility pole (Half Moon Bay / rural town streets only).
  Blocks _buildTimberPole() {
    final m = Blocks(painted: true, capacity: 512);
    m.color = linearColor(0x5b4431);
    const n = 8;
    for (var i = 0; i < n; i++) {
      final a0 = i * 2 * math.pi / n, a1 = (i + 1) * 2 * math.pi / n;
      m.quad(
        V3(math.cos(a0) * 0.16, -0.5, math.sin(a0) * 0.16),
        V3(math.cos(a1) * 0.16, -0.5, math.sin(a1) * 0.16),
        V3(math.cos(a1) * 0.11, 9.6, math.sin(a1) * 0.11),
        V3(math.cos(a0) * 0.11, 9.6, math.sin(a0) * 0.11),
      );
    }
    m.color = linearColor(0x6e543c);
    m.box(0, 8.85, 0.12, 2.35, 0.14, 0.13);
    m.color = linearColor(0x88a29c);
    for (final dx in const [-0.95, -0.35, 0.95]) {
      m.box(dx, 9.0, 0.12, 0.11, 0.14, 0.11);
    }
    return m;
  }

  Blocks _buildHydrant({required bool sfStyle}) {
    final m = Blocks(painted: true, capacity: 256);
    final body = sfStyle ? linearColor(0xe6e4dc) : linearColor(0xe2b11e);
    final cap = sfStyle ? linearColor(0xb8241d) : linearColor(0xd09e14);
    m.color = body;
    m.box(0, 0.0, 0, 0.24, 0.62, 0.24, flare: 1.15);
    m.box(0, 0.42, 0, 0.36, 0.12, 0.12);
    m.color = cap;
    m.box(0, 0.62, 0, 0.26, 0.14, 0.26, flare: 1.12);
    m.box(0, 0.76, 0, 0.10, 0.06, 0.10);
    return m;
  }

  Blocks _buildBench() {
    final m = Blocks(painted: true, capacity: 256);
    m.color = linearColor(0x2c3032);
    for (final x in const [-0.72, 0.72]) {
      m.box(x, 0.0, 0.0, 0.07, 0.45, 0.52);
      m.box(x, 0.45, 0.22, 0.06, 0.42, 0.06);
    }
    m.color = linearColor(0x7c5739);
    m.box(0, 0.43, 0.0, 1.75, 0.06, 0.44);
    m.box(0, 0.68, 0.21, 1.75, 0.28, 0.05);
    return m;
  }

  Blocks _buildBin() {
    final m = Blocks(painted: true, capacity: 128);
    m.color = linearColor(0x2c3b36);
    m.box(0, 0.0, 0, 0.48, 0.92, 0.48, flare: 0.92);
    m.color = linearColor(0x1c2224);
    m.box(0, 0.92, 0, 0.52, 0.12, 0.52);
    return m;
  }

  /// Open-air architectural California transit shelter (SF Muni / SamTrans):
  /// light brushed-steel frame, slender mullions with genuinely open glass bays
  /// (never a solid dark box from behind!), cream double-sided transit map
  /// vitrine on the end bay, cantilevered roof with bright soffit, and bench.
  Blocks _buildBusShelter() {
    final m = Blocks(painted: true, capacity: 512);
    // Brushed steel structural columns & rear frame mullions.
    m.color = linearColor(0x7d868c);
    for (final x in const [-1.65, 1.65]) {
      m.box(x, 0.0, 0.62, 0.09, 2.42, 0.09);
      m.box(x, 0.0, -0.58, 0.08, 2.36, 0.08);
    }
    for (final x in const [-0.55, 0.55]) {
      m.box(x, 0.0, 0.62, 0.06, 2.40, 0.06);
    }
    // Low architectural kickplate & mid transom rails on rear/left (open bays
    // above and below so it reads light and transparent from front AND behind!).
    m.color = linearColor(0x697278);
    m.box(0, 0.14, 0.62, 3.22, 0.16, 0.04);
    m.box(0, 1.12, 0.62, 3.22, 0.055, 0.04);
    m.box(0, 2.26, 0.62, 3.22, 0.07, 0.05);
    m.box(-1.65, 0.14, 0.02, 0.04, 0.16, 1.12);
    m.box(-1.65, 1.12, 0.02, 0.04, 0.055, 1.12);
    // Cantilevered roof fascia with light grey-silver underside soffit.
    m.color = linearColor(0x4b555c);
    m.box(0, 2.42, 0.0, 3.78, 0.11, 1.56);
    m.color = linearColor(0xa6aeb2);
    m.box(0, 2.37, 0.0, 3.64, 0.05, 1.44);
    // Double-sided cream illuminated Muni route-map / ad vitrine on right bay.
    m.color = linearColor(0x525b61);
    m.box(1.65, 0.24, 0.02, 0.14, 1.96, 1.14);
    m.color = linearColor(0xeae4d3);
    m.box(1.65, 0.34, 0.02, 0.16, 1.72, 0.98);
    // Subtle Muni crimson-and-gold header band on both faces of the vitrine.
    m.color = linearColor(0xb83228);
    m.box(1.65, 1.88, 0.02, 0.17, 0.16, 0.96);
    // Warm redwood bench clearly visible through the open back frame.
    m.color = linearColor(0x8e6442);
    m.box(-0.22, 0.46, 0.34, 2.24, 0.065, 0.42);
    m.box(-0.22, 0.72, 0.52, 2.24, 0.24, 0.05);
    m.color = linearColor(0x4a5258);
    for (final x in const [-1.1, 0.66]) {
      m.box(x, 0.0, 0.34, 0.07, 0.46, 0.38);
    }
    return m;
  }

  /// Orange-and-white striped California Type-III road-closed barricade.
  Blocks _buildBarricade() {
    final m = Blocks(painted: true, capacity: 256);
    m.color = linearColor(0x35383a);
    for (final x in const [-1.1, 1.1]) {
      m.box(x, 0.0, 0, 0.08, 1.35, 0.08);
      m.box(x, 0.0, 0, 0.08, 0.08, 1.15);
    }
    for (final y in const [0.42, 0.80, 1.14]) {
      m.color = linearColor(0xe85a14);
      m.box(0, y, 0, 2.6, 0.20, 0.06);
      m.color = linearColor(0xf4f2e8);
      for (final sx in const [-0.85, 0.0, 0.85]) {
        m.box(sx, y, 0.035, 0.42, 0.18, 0.02);
        m.box(sx, y, -0.035, 0.42, 0.18, 0.02);
      }
    }
    // Two orange safety cones beside the barricade.
    m.color = linearColor(0xef5b11);
    for (final x in const [-1.75, 1.75]) {
      m.box(x, 0.0, 0.28, 0.32, 0.05, 0.32);
      m.box(x, 0.05, 0.28, 0.12, 0.62, 0.12, flare: 2.1);
    }
    return m;
  }

  /// Timber & steel chain-link road-end fence gate (natural street end).
  Blocks _buildEndFence() {
    final m = Blocks(painted: true, capacity: 256);
    m.color = linearColor(0x634b35);
    for (final x in const [-2.6, -0.9, 0.9, 2.6]) {
      m.box(x, 0.0, 0, 0.14, 1.45, 0.14);
    }
    m.color = linearColor(0x7d6247);
    m.box(0, 0.45, 0, 5.4, 0.14, 0.06);
    m.box(0, 1.05, 0, 5.4, 0.14, 0.06);
    m.color = linearColor(0xd4a418);
    for (final x in const [-1.8, 0.0, 1.8]) {
      m.box(x, 1.05, 0.04, 0.34, 0.12, 0.02);
      m.box(x, 1.05, -0.04, 0.34, 0.12, 0.02);
    }
    return m;
  }

  /// Unit circular LED lens disc facing -Z with radial UV0 (0..1) so
  /// `signal.fmat` renders a saturated core and luminous halo in daylight.
  MeshGeometry _buildLensDisk() {
    const n = 12;
    final pos = <double>[0, 0, 0];
    final nor = <double>[0, 0, -1];
    final uv0 = <double>[0.5, 0.5];
    final idx = <int>[];
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      final ca = math.cos(a), sa = math.sin(a);
      pos.addAll([ca * 0.5, sa * 0.5, 0]);
      nor.addAll([0, 0, -1]);
      uv0.addAll([0.5 + ca * 0.5, 0.5 + sa * 0.5]);
    }
    for (var i = 0; i < n; i++) {
      idx.addAll([0, 1 + (i + 1) % n, 1 + i]);
    }
    return MeshGeometry.fromArrays(
      positions: Float32List.fromList(pos),
      normals: Float32List.fromList(nor),
      texCoords: Float32List.fromList(uv0),
      indices: idx,
      retainCpuData: false,
    );
  }

  /// Iconic San Francisco Muni N-Judah Light Rail Vehicle (silver body,
  /// warm Muni red/orange wave stripe, tinted windows, bogies, roof pantograph).
  Mesh _buildMuniTram() {
    final m = Blocks(painted: true, capacity: 1024);
    // Undercarriage & bogies (17.6 m long x 2.65 m wide).
    m.color = linearColor(0x1f2225);
    m.box(0, 0.22, 0, 2.38, 0.42, 17.2);
    for (final z in const [-5.8, 0.0, 5.8]) {
      m.box(0, 0.0, z, 2.0, 0.44, 2.4);
    }
    // Silver stainless-steel body shell.
    m.color = linearColor(0xc2c7cb);
    m.box(0, 0.58, 0, 2.64, 2.58, 17.8, flare: 1.02);
    // Signature SF Muni red-orange livery band along both sides & ends.
    m.color = linearColor(0xc82a23);
    m.box(0, 1.08, 0, 2.68, 0.34, 17.85);
    m.color = linearColor(0xe07b24);
    m.box(0, 0.90, 0, 2.67, 0.14, 17.83);
    // Dark tinted passenger windows & wrap-around cab windshields.
    m.color = linearColor(0x131b21);
    m.box(0, 1.65, 0, 2.67, 0.92, 16.4);
    m.box(0, 1.62, -8.92, 2.28, 1.05, 0.08);
    m.box(0, 1.62, 8.92, 2.28, 1.05, 0.08);
    // Amber LED route sign header ("N JUDAH").
    m.color = linearColor(0xf2a61e);
    m.box(0, 2.78, -8.93, 1.35, 0.22, 0.05);
    m.box(0, 2.78, 8.93, 1.35, 0.22, 0.05);
    // Headlights & red tail markers.
    m.color = linearColor(0xfff4d4);
    for (final x in const [-0.82, 0.82]) {
      m.box(x, 0.84, -8.93, 0.24, 0.16, 0.05);
      m.box(x, 0.84, 8.93, 0.24, 0.16, 0.05);
    }
    // Roof HVAC pods.
    m.color = linearColor(0x989fa4);
    for (final z in const [-4.2, 4.2]) {
      m.box(0, 3.16, z, 1.95, 0.34, 3.6);
    }
    // Diamond pantograph reaching cleanly up to the 5.45 m overhead contact wire!
    m.color = linearColor(0x3a3e42);
    m.box(0, 3.18, 0, 0.95, 0.16, 1.2);
    m.beam(
      const V3(0, 3.3, -0.45),
      const V3(0, 4.4, -1.25),
      const V3(1, 0, 0),
      const V3(1, 0, 0),
      0.04,
      -0.04,
      0.04,
    );
    m.beam(
      const V3(0, 4.4, -1.25),
      const V3(0, 5.42, 0.0),
      const V3(1, 0, 0),
      const V3(1, 0, 0),
      0.04,
      -0.04,
      0.04,
    );
    m.beam(
      const V3(0, 3.3, 0.45),
      const V3(0, 4.4, 1.25),
      const V3(1, 0, 0),
      const V3(1, 0, 0),
      0.04,
      -0.04,
      0.04,
    );
    m.beam(
      const V3(0, 4.4, 1.25),
      const V3(0, 5.42, 0.0),
      const V3(1, 0, 0),
      const V3(1, 0, 0),
      0.04,
      -0.04,
      0.04,
    );
    // Carbon contact shoe touching wire at y = 5.45 m.
    m.box(0, 5.41, 0, 1.45, 0.05, 0.12);
    return Mesh(m.mesh(), metal);
  }
}

/// Renders ALL active traffic signal LED lenses + night street-lamp glows in
/// a SINGLE `InstancedMesh` draw call!
class SignalLightsView {
  SignalLightsView(MeshGeometry lensDisk, FmatMaterial material)
    : _instances = InstancedMesh(
        geometry: lensDisk,
        material: material,
        cullInstances: true,
      ) {
    node.addComponent(InstancedMeshComponent(_instances));
  }

  final node = Node(name: 'SignalLights')
    ..shadowCastingMode = ShadowCastingMode.off;
  final InstancedMesh _instances;

  // Pure ACES-safe saturated signal colors (near-zero off-channels so bright
  // HDR values stay vivid red, amber, or emerald green instead of washing white).
  static final _redCol = vm.Vector4(1.0, 0.012, 0.004, 1.0);
  static final _yelCol = vm.Vector4(1.0, 0.36, 0.004, 1.0);
  static final _grnCol = vm.Vector4(0.0, 1.0, 0.16, 1.0);
  static final _lampCol = vm.Vector4(1.0, 0.78, 0.38, 1.0);

  void update(
    Iterable<SignalHeadInstance> heads,
    Iterable<V3> lamps,
    V3 eye,
    V3 origin,
    double time,
    double night,
  ) {
    var used = 0;
    void put(vm.Matrix4 m, vm.Vector4 col) {
      if (used == _instances.instanceCount) {
        _instances.addInstance(m, color: col);
      } else {
        _instances.setInstanceTransform(used, m);
        _instances.setInstanceColor(used, col);
      }
      used++;
    }

    const reachSq = 440.0 * 440.0;
    for (final h in heads) {
      final dx = h.worldPos.x - eye.x, dz = h.worldPos.z - eye.z;
      final distSq = dx * dx + dz * dz;
      if (distSq > reachSq) continue;
      final dist = math.sqrt(distSq);
      final aspect = SignalController.aspectFor(h.intersection, h.axis, time);
      final r = h.faceRight;
      final n = h.faceNormal;
      for (final (dy, col, on) in [
        (0.33, _redCol, aspect == SignalAspect.red),
        (0.0, _yelCol, aspect == SignalAspect.yellow),
        (-0.33, _grnCol, aspect == SignalAspect.green),
      ]) {
        final px = h.worldPos.x - origin.x;
        final py = h.worldPos.y + dy - origin.y;
        final pz = h.worldPos.z - origin.z;
        // Scale lit LED gently with distance (0.38 m close -> 1.05 m at 150+ m)
        // so red, amber, and green stay unmistakably visible at 150 m in sun!
        final s = on ? (0.38 + dist * 0.0038).clamp(0.38, 1.05) : 0.28;
        final m = vm.Matrix4.identity();
        final a = m.storage;
        a[0] = r.x * s;
        a[2] = r.z * s;
        a[5] = s;
        a[8] = -n.x * s;
        a[10] = -n.z * s;
        a[12] = px;
        a[13] = py;
        a[14] = pz;
        put(m, vm.Vector4(col.r, col.g, col.b, on ? 1.0 : 0.0));
      }
    }

    // Street-lamp glowing diffusers at dusk & night.
    if (night > 0.08) {
      const lampReachSq = 320.0 * 320.0;
      final col = vm.Vector4(_lampCol.r, _lampCol.g, _lampCol.b, night * 1.4);
      for (final l in lamps) {
        final dx = l.x - eye.x, dz = l.z - eye.z;
        final distSq = dx * dx + dz * dz;
        if (distSq > lampReachSq) continue;
        // A flat glass is a line from down the street. The bowl of a real one
        // hangs below its hood and shines at whoever looks up at it.
        final to = (eye - l).unit, n = (to - const V3(0, .7, 0)).unit;
        final r = const V3(0, 1, 0).cross(n).unit, u = n.cross(r);
        final s = 1 + math.sqrt(distSq) * .008, w = .42 * s, h = .27 * s;
        put(
          vm.Matrix4(
            r.x * w,
            r.y * w,
            r.z * w,
            0, //
            u.x * h,
            u.y * h,
            u.z * h,
            0,
            -n.x,
            -n.y,
            -n.z,
            0,
            l.x - origin.x,
            l.y - origin.y,
            l.z - origin.z,
            1,
          ),
          col,
        );
      }
    }

    while (_instances.instanceCount > used) {
      _instances.removeInstanceAt(_instances.instanceCount - 1);
    }
  }
}

/// Animated San Francisco Muni N-Judah tram running along loaded `tram == 1`
/// street corridors and obeying traffic signals at crossings (e.g. 19th Ave!).
class MuniTramRunner {
  MuniTramRunner(Mesh tramMesh) : _mesh = tramMesh {
    node.add(_tramNode = Node(name: 'MuniTram', mesh: _mesh)..visible = false);
  }

  final Mesh _mesh;
  final node = Node(name: 'MuniTrams');
  late final Node _tramNode;

  final _chains = <List<V3>>[];
  List<V3>? _activeChain;
  double _dist = 0;
  double _speed = 7.5;
  int _dir = 1;

  /// Metres until the tail has left the highway, once it has started across.
  double _crossing = 0;

  /// Metres from the nose to the highway's lanes, across them, and a point in
  /// the middle. Carriageways with no room for a tram between count as one.
  (double, double, V3) _highwayAhead(
    List<V3> chain,
    double Function(double x, double z) ground,
    bool Function(V3 p, double radius) clear,
  ) {
    const step = 1.5;
    double? from, to;
    for (var d = 0.0; d < (from == null ? 40 : from + 90); d += step) {
      final (p, _) = _sampleChain(chain, _dist + (8.9 + d) * _dir, _dir);
      if (clear(V3(p.x, ground(p.x, p.z), p.z), 1.6)) {
        if (to != null && d - to > 19) break;
      } else {
        from ??= math.max(0, d - step);
        to = d + step;
      }
    }
    if (from == null || to == null) return (double.infinity, 0, V3.zero);
    final at = _dist + (8.9 + (from + to) / 2) * _dir;
    final (p, _) = _sampleChain(chain, at, _dir);
    return (from, to - from, V3(p.x, ground(p.x, p.z), p.z));
  }

  V3 position = V3.zero;
  double heading = 0;
  bool active = false;

  void setRoutes(Iterable<List<V3>> rawSegments) {
    // Stitch connected Judah Street tram segments into continuous corridors.
    final segs = [
      for (final s in rawSegments)
        if (s.length >= 2) List<V3>.of(s),
    ];
    _chains.clear();
    final used = List<bool>.filled(segs.length, false);
    for (var i = 0; i < segs.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final chain = List<V3>.of(segs[i]);
      var grew = true;
      while (grew) {
        grew = false;
        for (var j = 0; j < segs.length; j++) {
          if (used[j]) continue;
          final s = segs[j];
          if ((chain.last - s.first).length < 4.0) {
            chain.addAll(s.skip(1));
            used[j] = true;
            grew = true;
          } else if ((chain.first - s.last).length < 4.0) {
            chain.insertAll(0, s.take(s.length - 1));
            used[j] = true;
            grew = true;
          }
        }
      }
      if (_chainLength(chain) > 80.0) _chains.add(chain);
    }
    _chains.sort((a, b) => _chainLength(b).compareTo(_chainLength(a)));
    // More map arriving must not move a tram that is already on its way.
    if (active) {
      for (final chain in _chains) {
        final (at, off) = _along(chain, position);
        if (off > 2) continue;
        _activeChain = chain;
        _dist = at;
        final (_, fwd) = _sampleChain(chain, at, 1);
        _dir = fwd.dot(V3(math.sin(heading), 0, -math.cos(heading))) < 0
            ? -1
            : 1;
        return;
      }
    }
    active = false;
    _crossing = 0;
    _tramNode.visible = false;
    _activeChain = _chains.isNotEmpty ? _chains.first : null;
    if (_activeChain != null) {
      // Seed the Muni N-Judah tram near the eastern end of the Judah corridor
      // (approaching 19th Avenue & Judah) so drivers see the SF streetcar!
      final chain = _activeChain!;
      var bestDist = 0.0, acc = 0.0, bestErr = double.infinity;
      for (var i = 0; i < chain.length - 1; i++) {
        final mid = (chain[i] + chain[i + 1]) * 0.5;
        final err = (mid.x - 46025.0).abs();
        if (err < bestErr) {
          bestErr = err;
          bestDist = acc + (chain[i + 1] - chain[i]).length * 0.5;
        }
        acc += (chain[i + 1] - chain[i]).length;
      }
      _dist = bestDist.clamp(16.0, math.max(16.0, acc - 16.0));
    }
  }

  void update(
    double dt,
    V3 eye,
    V3 origin,
    double time,
    double Function(double x, double z) ground,
    SignalController signals,
    List<PriorityPath> priority, {
    CarState? player,
    Iterable<TrafficCar> highway = const [],
    bool Function(V3 p, double radius)? highwayClear,
  }) {
    final chain = _activeChain;
    if (chain == null) {
      active = false;
      _tramNode.visible = false;
      return;
    }
    final total = _chainLength(chain);
    if (total < 40) {
      active = false;
      _tramNode.visible = false;
      return;
    }

    final (pos, fwd) = _sampleChain(chain, _dist, _dir);
    final h = xzHeading(fwd);
    final dx = pos.x - eye.x, dz = pos.z - eye.z;
    if (dx * dx + dz * dz > 550 * 550) {
      active = false;
      _tramNode.visible = false;
      return;
    }

    // Track samples are planar. Check the full length of the tram at its
    // actual height, including the frame a new chain is first streamed.
    final here = V3(pos.x, ground(pos.x, pos.z) + .05, pos.z);
    if (!active && priority.any((path) => path.covers(here, 9.0))) return;
    // Obey traffic signals ahead along the tram track!
    final stopDist = signals.redStopDistance(
      pos,
      h,
      time,
      speed: _speed,
      lookAhead: 40.0,
    );
    var clear = stopDist == null ? double.infinity : stopDist - 9.2;
    // Once it has started over the highway it goes all the way.
    if (_crossing > 0) clear = double.infinity;
    if (_crossing <= 0) {
      for (final path in priority) {
        clear = math.min(clear, path.room(here, fwd, 8.9));
      }
      if (highwayClear != null && player != null) {
        final (near, across, middle) = _highwayAhead(
          chain,
          ground,
          highwayClear,
        );
        final over = near + across + 18.5;
        final need = crossingTime(over, _speed, 8.5) + 1.5;
        if (near.isFinite) {
          if (near < 8 &&
              stopDist == null &&
              clear > near + .5 &&
              signals.holdsHighway(middle, time, need) &&
              highwayGap(middle, highway, player) > need) {
            _crossing = over;
          } else {
            clear = math.min(clear, near - .5);
          }
        }
      }
    }
    final targetSpeed = clear < .2
        ? 0.0
        : math.min(8.5, math.sqrt(3.6 * clear));
    _speed += (targetSpeed - _speed).clamp(-3.5 * dt, 2.0 * dt);
    if (dt > 0 && _speed * dt > clear) _speed = math.max(0, clear / dt);
    _dist += _speed * dt * _dir;
    if (_crossing > 0) _crossing -= _speed * dt;
    if (_dist > total - 15) {
      _dist = total - 15;
      _dir = -1;
    } else if (_dist < 15) {
      _dist = 15;
      _dir = 1;
    }

    final (nextPos, nextFwd) = _sampleChain(chain, _dist, _dir);
    final y = ground(nextPos.x, nextPos.z) + 0.05;
    position = V3(nextPos.x, y, nextPos.z);
    heading = xzHeading(nextFwd);
    active = true;
    final tx = position.x - eye.x, tz = position.z - eye.z;
    _tramNode
      ..visible = true
      ..shadowCastingMode = (tx * tx + tz * tz < 80 * 80)
          ? ShadowCastingMode.on
          : ShadowCastingMode.off
      ..localTransform = (vm.Matrix4.translationValues(
        position.x - origin.x,
        position.y - origin.y,
        position.z - origin.z,
      )..rotateY(-heading));
  }

  /// Solid collision block for the moving tram.
  Block? get solidBlock {
    if (!active) return null;
    return streetBox(
      position,
      heading,
      1.35,
      8.9,
      position.y - 0.5,
      position.y + 3.4,
    );
  }

  /// Distance along [pts] of the point nearest to [p], and how far off it is.
  static (double, double) _along(List<V3> pts, V3 p) {
    var acc = 0.0, at = 0.0, off = double.infinity;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i], d = pts[i + 1] - a, len = d.length;
      if (len < 1e-4) continue;
      final t = (((p.x - a.x) * d.x + (p.z - a.z) * d.z) / (len * len)).clamp(
        0.0,
        1.0,
      );
      final o = xzDist(p, a + d * t);
      if (o < off) (at, off) = (acc + len * t, o);
      acc += len;
    }
    return (at, off);
  }

  static double _chainLength(List<V3> pts) {
    var sum = 0.0;
    for (var i = 0; i < pts.length - 1; i++) {
      sum += (pts[i + 1] - pts[i]).length;
    }
    return sum;
  }

  static (V3 pos, V3 fwd) _sampleChain(List<V3> pts, double dist, int dir) {
    var acc = 0.0;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i], b = pts[i + 1];
      final d = b - a;
      final len = d.length;
      if (acc + len >= dist || i == pts.length - 2) {
        final t = len > 1e-4 ? ((dist - acc) / len).clamp(0.0, 1.0) : 0.0;
        final f = d.unit * dir.toDouble();
        return (a + d * t, f);
      }
      acc += len;
    }
    return (pts.first, const V3(1, 0, 0));
  }
}
