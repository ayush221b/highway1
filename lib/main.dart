import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart' hide Material, View;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/gpu.dart'
    show graphicsContextLost, recoverLostGraphicsContext;
import 'package:flutter_scene/scene.dart';

import 'package:web/web.dart' as web;

import 'core/contracts.dart';
import 'core/game_log.dart';
import 'game/camera_rig.dart';
import 'game/frame_pace.dart';
import 'game/game.dart';
import 'game/graphics_card.dart';
import 'game/graphics_timer.dart';
import 'game/speed_check.dart';
import 'game/starting.dart';
import 'game/trial.dart';
import 'sim/autopilot.dart';
import 'ui/download_web.dart';
import 'ui/game_ui.dart';
import 'world/slant.dart';
import 'world/thin.dart';

/// Test hooks: ?go=place or ?go=metres starts driving at once, ?auto=1 lets the car drive
/// itself, ?view=inside picks a camera, ?hour= and ?bare=1 hide the display.
/// ?card=Apple+M1 makes Auto start as on that graphics chip.
/// ?scenic=number starts that scenic drive, &run=all all of them from there,
/// &left=metres close to its end.
/// ?speedcheck=1 is for players too: a fixed drive, then how it ran.
final _ask = Uri.base.queryParameters;
final _trial = _ask['trial'] == null ? null : Trial(_ask['trial']!);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Recovery keeps a second copy of every texture, which for a whole coast is
  // gigabytes. `_watchGraphics` offers to carry on from the saved spot instead.
  recoverLostGraphicsContext = false;
  runApp(const HighwayApp());
}

class HighwayApp extends StatelessWidget {
  const HighwayApp({super.key});
  @override
  Widget build(BuildContext context) => const MaterialApp(
    title: 'Highway 1',
    debugShowCheckedModeBanner: false,
    home: ColoredBox(color: Color(0xFF16262B), child: GamePage()),
  );
}

class GamePage extends StatefulWidget {
  const GamePage({super.key});
  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> {
  // WebGL completion is reported a browser turn after submission. Allow
  // that notification to arrive without repeating the previous picture.
  final _scene = Scene()..maxGpuFramesInFlight = 3;
  final _log = LocalLog(
    () => web.window.localStorage.getItem('highway1.log'),
    (v) => web.window.localStorage.setItem('highway1.log', v),
  );
  late GameUiModel _ui = GameUiModel()..loading(0);
  Game? _game;
  final _pace = FramePace();
  final _card = _ask['card'] ?? graphicsCard();
  late final _cardClass = cardClass(_card);
  final _speedCheck = _ask['speedcheck'] == '1' ? SpeedCheck() : null;
  final _work = Stopwatch(), _slow = <String>[];

  /// Milliseconds the last frame took on the main thread, start to finish.
  double _worked = 0;
  Duration _at = Duration.zero;
  Size _pixels = Size.zero;
  late PictureQuality _quality = _ui.settings.quality;
  var _frames = 0, _ticks = 0, _bare = 0, _roadless = 0;
  late final JSFunction _blur = ((web.Event _) => _game?.loseFocus()).toJS;
  late final StreamSubscription<web.Event> _visibility;

  @override
  void initState() {
    super.initState();
    _pace.begin(FramePace.firstStep(_cardClass));
    HardwareKeyboard.instance.addHandler(_key);
    web.window.addEventListener('blur', _blur);
    _visibility = web.document.onVisibilityChange.listen((_) {
      if (web.document.hidden) _game?.loseFocus();
    });
    unawaited(_load());
    _watch = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _watchGraphics(),
    );
  }

  late final Timer _watch;
  static void _reload() => web.window.location.reload();

  void _watchGraphics() {
    if (!graphicsContextLost.value || _ui.screen == UiScreen.failure) return;
    if (_game?.phase == Phase.driving) _ui.checkpoint();
    _game?.stop();
    _log.event('graphics_lost', {'s': _game?.s.round()});
    _ui
      ..onRetry = _reload
      ..fail(
        'The browser stopped the 3D view, usually because memory ran low. Close some tabs, then try again to carry on from here.',
      );
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _watch.cancel();
    web.window.removeEventListener('blur', _blur);
    unawaited(_visibility.cancel());
    _game?.stop();
    unawaited(_game?.audio.dispose());
    super.dispose();
  }

  /// Name, draws, microseconds and vertices of each drawing pass, for
  /// measuring.
  String _passes() => [
    for (final v in _scene.renderStats.latest?.views ?? const [])
      for (final p in v.passes)
        if (p.cpuMicros > 150)
          '${p.name.replaceAll(' ', '_')}:${p.counters.draws}/${p.cpuMicros}/${p.counters.vertices ~/ 1000}k',
  ].join(' ');

  bool _key(KeyEvent e) {
    if (_ui.screen == UiScreen.opening) {
      if (e is KeyDownEvent) _ui.pressAnyKey();
      return true;
    }
    if (_ui.screen == UiScreen.driving) {
      return _game?.controls.key(e) ?? false;
    }
    return false;
  }

  bool get _loading => mounted && _ui.screen == UiScreen.loading;

  Future<void> _load() async {
    try {
      final game = await Game.load(
        _scene,
        base:
            _ask['route'] ??
            const String.fromEnvironment('ROAD', defaultValue: 'route/'),
        log: _log,
        progress: (v) {
          if (_loading) _ui.loading(v);
        },
        ui: (road, features) {
          if (!_loading) throw StateError('Loading cancelled');
          final next = GameUiModel(road: road, features: features, log: _log)
            ..loading(.4);
          next.probeStorage();
          // A phone has no keys to press: know that before the first touch.
          if (web.window.matchMedia('(pointer: coarse)').matches) {
            next.useTouch(true);
          }
          next.onSavePicture = _savePicture;
          next.onCaptureThumbnail = _captureThumbnail;
          next.onRetry = _reload;
          // For the browser tests, which press keys until a name comes up.
          next.onSelected = (name) => globalContext['selected'] = name.toJS;
          setState(() => _ui = next);
          return next;
        },
      ).timeout(const Duration(seconds: 120));
      if (!_loading) return;
      setState(() => _game = game);
      if (_ask['view'] case final v?) {
        game.camera.view = View.values.asNameMap()[v] ?? View.chase;
      }
      if (double.tryParse(_ask['hour'] ?? '') case final h? when h.isFinite) {
        game.conditions.hour = h;
      }
      if (Weather.values.asNameMap()[_ask['weather']] case final w?) {
        game.conditions.weather = w;
      }
      if (_ask['cam']?.split(',').map(double.tryParse).nonNulls.toList() case [
        final a,
        final b,
        final c,
        final d,
        final e,
        final f,
        final g,
      ]) {
        game.testCamera = (V3(a, b, c), V3(d, e, f), g);
      }
      final go = _ask['go'] ?? '';
      final nth = (int.tryParse(_ask['scenic'] ?? '') ?? 0) - 1;
      final scenic = _ui.scenic.drives.asMap()[nth];
      final start = _speedCheck != null
          ? SpeedCheck.start
          : double.tryParse(go) ??
                scenic?.start ??
                game.features.places.where((p) => p.name == go).firstOrNull?.s;
      if (start case final at? when at.isFinite) {
        game.selfDriving = _ask['auto'] == '1' || _speedCheck != null;
        if (_speedCheck != null) {
          _ui.speedChecking = true;
          game.conditions
            ..hour = SpeedCheck.hour
            ..weather = Weather.clear;
          game.ignoreSignals = true;
        }
        game.glide = double.tryParse(_ask['glide'] ?? '') ?? 0;
        game.opened();
        _ui.ready();
        if (scenic != null) {
          _ui
            ..s = at
            ..travelToDrive(nth, all: _ask['run'] == 'all');
          if (double.tryParse(_ask['left'] ?? '') case final left?) {
            unawaited(game.drive(scenic.end - left, fresh: true));
          }
        } else {
          _ui.start(at);
        }
        if (_ui.firstDrive) _ui.back();
        if (_ask['dest'] case final destName?) {
          if (_ui.tripPlaceNamed(destName) case final target?) {
            _ui.navigateTo(target, how: 'drive');
          }
        }
        switch (_ask['open']) {
          case 'atlas':
            _ui.open(UiScreen.atlas);
          case 'trips':
            _ui.pause();
            _ui.open(UiScreen.trips);
          case 'pause':
            _ui.pause();
          case 'start':
            _ui.quit();
          case 'scenic':
            _ui
              ..quit()
              ..open(UiScreen.scenic);
        }
      } else {
        // Give up only when nothing moves any more: a slow phone may need a
        // minute, and is still getting there.
        final watch = Stopwatch()..start(), whole = Stopwatch()..start();
        var built = -1, most = 1;
        while (!game.ready()) {
          if (!_loading) return;
          if (game.world.groundMissing(game.car.state.position)) {
            throw StateError('Ground missing at the start of the drive');
          }
          if (web.document.hidden || game.world.built != built) watch.reset();
          built = game.world.built;
          most = math.max(most, game.world.pending);
          _ui.loading(
            math.max(
              _ui.progress ?? .8,
              .8 + .2 * (1 - game.world.pending / most) * .95,
            ),
          );
          if (watch.elapsed.inSeconds >= 30 ||
              whole.elapsed.inSeconds >= longestWait) {
            throw TimeoutException('Waiting for the first road and ground');
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (!_loading) return;
        game.opened();
        final still = double.tryParse(_ask['film'] ?? '');
        final calm = WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations;
        if (still != null || (_ui.settings.openingFilm && !calm)) {
          game.openFilm(still: still);
        } else {
          _ui.ready();
        }
      }
    } catch (e, st) {
      if (!_loading) return;
      _game?.stop();
      debugPrint('Highway 1 could not start: $e\n$st');
      _log.event('start_failed', {'reason': '$e'.split('\n').first});
      final graphics = web.HTMLCanvasElement().getContext('webgl2') == null;
      _ui.fail(graphics ? null : startProblem(e));
      _ui.onRetry = _reload;
    }
  }

  final _picture = GlobalKey();

  Future<void> _savePicture() async {
    final view = _picture.currentContext!.findRenderObject()!;
    final image = await (view as RenderRepaintBoundary).toImage(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final ByteData? data;
    try {
      data = await image.toByteData(format: ImageByteFormat.png);
    } finally {
      image.dispose();
    }
    final place = _ui
        .placeAt(_game!.s)
        .name
        .replaceAll(RegExp('[^A-Za-z]+'), '-');
    downloadPicture(data!.buffer.asUint8List(), name: 'highway-1-$place.png');
    _log.event('photo_saved', {'s': _game!.s.round()});
  }

  /// A small picture for the list of saved trips, copied from what is already
  /// on screen. Asking Flutter to draw it again put that small picture in the
  /// corner of a black window for a frame, at every save.
  Future<String?> _captureThumbnail() async {
    final screen = _screen(web.document);
    if (screen == null) return null;
    // The middle of the view: the car and the road, between the displays.
    const part = .5, left = .25, top = .44;
    final wide = screen.width * part, tall = screen.height * part;
    final ratio = math.min(1.0, 320 / math.max(wide, tall));
    final canvas = web.HTMLCanvasElement()
      ..width = (wide * ratio).round()
      ..height = (tall * ratio).round();
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx == null) return null;
    ctx.drawImage(
      screen,
      screen.width * left,
      screen.height * top,
      wide,
      tall,
      0,
      0,
      canvas.width,
      canvas.height,
    );
    return canvas.toDataURL('image/jpeg', 0.84.toJS);
  }

  /// The canvas Flutter shows the game on, which sits in a shadow tree.
  static web.HTMLCanvasElement? _screen(JSObject root) {
    web.HTMLCanvasElement? best;
    final all = root.callMethod<web.NodeList>(
      'querySelectorAll'.toJS,
      '*'.toJS,
    );
    for (var i = 0; i < all.length; i++) {
      final e = all.item(i) as web.Element;
      final inside = e.shadowRoot;
      final found = e.tagName.toLowerCase() == 'canvas'
          ? e as web.HTMLCanvasElement
          : inside == null
          ? null
          : _screen(inside);
      if (found != null &&
          found.width * found.height >
              (best?.width ?? 0) * (best?.height ?? 0)) {
        best = found;
      }
    }
    return best;
  }

  int _held = 0;

  /// A speed check is about what Auto does, whatever the player has chosen.
  PictureQuality get _wanted =>
      _speedCheck == null ? _ui.settings.quality : PictureQuality.auto;

  PictureStep get _step =>
      _trial?.level ??
      PictureStep.values.asNameMap()[_ask['level']] ??
      switch (_quality) {
        PictureQuality.auto => _pace.step,
        PictureQuality.high => PictureStep.full,
        PictureQuality.medium => PictureStep.medium,
        PictureQuality.low => PictureStep.low,
        PictureQuality.lowest => PictureStep.least,
      };

  void _pictureQuality(Game g) {
    final window = _pixels.width * _pixels.height;
    final ultrawideFilm = g.phase == Phase.opening && window > 2600000;
    final step = ultrawideFilm && _step == PictureStep.full
        ? PictureStep.lean
        : _step;
    final scale = step.scale(window);
    _scene.renderQuality.tier = step == PictureStep.full
        ? RenderQualityTier.high
        : RenderQualityTier.medium;
    // Behind the loading cover, draw just enough to keep the shaders warm.
    // During an ultrawide opening film, hold 60% scale (~2064x864 + SMAA)
    // so full-screen close-ups never miss a 60 Hz frame.
    _scene.renderScale = g.covered
        ? .2
        : ultrawideFilm
        ? math.min(scale, .60)
        : scale;
    // MSAA can resolve wires thinner than a pixel. At ultrawide sizes the
    // extra samples cost too much bandwidth, and at Lowest a third more time
    // for each picture. Both paths keep AA on at every level.
    final aa = window <= 2300000 && step != PictureStep.least
        ? AntiAliasingMode.msaa
        : AntiAliasingMode.smaa;
    if (_scene.antiAliasingMode != aa) _scene.antiAliasingMode = aa;
    final (steps, size, reach) = step.shadows;
    g.sky
      ..rich = step == PictureStep.full
      ..groves = step.groves
      ..warming = step.groves && g.covered
      ..mixed = step.mixed
      ..shadowSteps = steps
      ..shadowSize = size
      ..shadowReach = reach;
    // During the opening, HDR sky reflections light the paint directly without
    // re-rendering 6 cubemap faces every second frame.
    g.carView
      ..localReflections = step.mirrors && g.phase != Phase.opening
      ..deep = step.groves;
    g.world.growth.reach = step.plants;
    g.world.fine = step.groves;
    g.lamps.most = step.lamps;
    g.world.patches.coarse = step.coarse;
    Slant.looks = step.looks;
  }

  /// Screens that show the road as it moves.
  static const _inView = {UiScreen.opening, UiScreen.start, UiScreen.driving};

  double get _drawnPixels =>
      _pixels.width * _pixels.height * _scene.renderScale * _scene.renderScale;

  void _logPace() => _log.event('frame_rate', {
    'screen': _pace.refresh > 0 ? (1 / _pace.refresh).round() : 0,
    'game': (_pace.limit ?? 0).round(),
    'fps': _pace.fps.round(),
    'level': _step.name,
    'setting': _quality.name,
    'pixels': _drawnPixels.round(),
    'window': (_pixels.width * _pixels.height).round(),
    'card': _cardClass.name,
    'work': double.parse(_worked.toStringAsFixed(1)),
  });

  /// Clocks this frame from here until everything is handed to the browser.
  void _timeFrame(Game g) {
    _work
      ..reset()
      ..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _work.stop();
      _worked = _work.elapsedMicroseconds / 1000;
      if (_speedCheck case final check? when check.driven && !check.done) {
        check.drew(waitForGraphics());
      } else if (_pace.wantsDrawing) {
        _pace.drew(waitForGraphics());
      }
      if (_trial != null && _worked > 7) {
        _slow.add(
          '${_worked.toStringAsFixed(1)}: ${g.spent.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(1)}').join(' ')} encode ${(_scene.renderStats.latest?.cpuMicros ?? 0) / 1000} ${_passes()}',
        );
        globalContext['slowFrames'] = _slow.join('\n').toJS;
      }
    });
  }

  void _checkSpeed(double gap, int held) {
    final check = _speedCheck;
    if (check == null || _ui.screen != UiScreen.driving) return;
    check.frame(
      gap,
      held: held,
      step: _step,
      pixels: _drawnPixels,
      work: _worked,
    );
    _ui.speedCheckLeft = check.left;
    if (!check.done) return;
    final ratio = web.window.devicePixelRatio;
    final report = check.report(
      card: cardName(_card),
      window: _pixels.width * _pixels.height,
      limit: _pace.limit,
      about:
          'Window: ${web.window.innerWidth} x ${web.window.innerHeight} at $ratio\n'
          'Browser: ${web.window.navigator.userAgent}',
    );
    _log.event('speed_check', {
      'fps': report.average.round(),
      'slowest': report.slowest,
      'level': _step.name,
      'pixels': report.pixels.round(),
      'card': _cardClass.name,
      'work': double.parse(report.work.toStringAsFixed(1)),
      'drawing': double.parse(report.drawing.toStringAsFixed(1)),
    });
    globalContext['speedCheck'] = report.text.toJS;
    _ui.showSpeed(report);
  }

  void _tick(Duration at, double dt) {
    final g = _game!;
    if (g.stage != null && globalContext['filming'].isA<JSBoolean>()) {
      // A film needs every drawing, however long the graphics card takes.
      _scene.maxGpuFramesInFlight = 0;
    }
    // Use the frame's own vsync timestamp rather than wall-clock callback time
    // so camera motion and followMusic never see browser scheduling jitter.
    final gap = _at == Duration.zero ? dt : (at - _at).inMicroseconds / 1e6;
    _timeFrame(g);
    final frameDt = gap > 0 && gap < .25 ? gap : dt;
    g.tick(frameDt);
    if (_wanted != _quality) {
      _quality = _wanted;
      _pace.begin(FramePace.firstStep(_cardClass));
      setState(() {});
    } else if (g.covered || !_inView.contains(_ui.screen)) {
      // Building a place behind its cover says nothing about driving there,
      // and a full-screen map can be slow without the road being too much.
      _pace.reset();
    } else if (g.stage == null &&
        _trial == null &&
        _pace.frame(
          gap,
          auto: _quality == PictureQuality.auto,
          held: _scene.pacedFrameCount - _held,
        )) {
      setState(() {});
    }
    if (_pace.settled()) _logPace();
    final held = _scene.pacedFrameCount - _held;
    _at = at;
    _held = _scene.pacedFrameCount;
    _pictureQuality(g);
    if (_trial case final trial?) {
      final was = trial.domCanvas;
      if (globalContext['trial'] case final JSString asked) {
        trial.change(asked.toDart);
      }
      trial.apply(_scene, g);
      if (trial.domCanvas != was) setState(() {});
    }
    Thin.pixel = Thin.pixelOf(
      g.camera.fov,
      _pixels.height * _scene.renderScale * _scene.adaptiveRenderScale,
    );
    if (g.phase == Phase.driving && !g.covered) _checkSpeed(gap, held);
    if (g.phase != Phase.travelling) _frames++;
    globalContext['spikeFrames'] = _frames.toJS;
    globalContext['heldFrames'] = _held.toJS;
    if (g.glide > 0) {
      // Counts for tool/drive.mjs: frames with no ground or road underneath.
      final at = g.car.state.position;
      if (g.world.height(at.x, at.z) == null) _bare++;
      if (!g.world.hasRoad(g.s)) _roadless++;
      globalContext['driveReport'] =
          '{"s":${g.s.round()},"bare":$_bare,"roadless":$_roadless,"pending":${g.world.pending},"tiles":${g.world.tileCount},"patches":${g.world.patches.count}}'
              .toJS;
    }
    // For tool/trailer, which waits for the place to be complete.
    globalContext['stageReady'] =
        (g.phase == Phase.driving && g.world.pending == 0 && !g.covered).toJS;
    if (_ui.screen == UiScreen.opening) {
      // For tool/film_test.mjs, which checks that every frame moves evenly.
      globalContext['filmFrame'] = [
        g.filmTime.toJS,
        g.audio.music.position.toJS,
      ].toJS;
    }
    // For tool/beach_test.mjs, which steers by it.
    final c = g.car.state, nose = Autopilot.forwardOf(c);
    globalContext['carAt'] = [
      c.position.x.toJS,
      c.position.z.toJS,
      math.atan2(nose.x, -nose.z).toJS,
      c.speed.toJS,
      c.wade.toJS,
      c.position.y.toJS,
    ].toJS;
    if (++_ticks % 10 == 0) {
      final guid = _ui.guidance;
      globalContext['gameState'] = jsonEncode({
        'phase': g.phase.name,
        'screen': _ui.screen.name,
        's': double.parse(g.s.toStringAsFixed(1)),
        'mph': double.parse((c.speed * 2.237).toStringAsFixed(1)),
        'gear': c.gear,
        'view': g.camera.view.name,
        'off': double.parse(g.offCentre.toStringAsFixed(2)),
        'hour': double.parse(g.conditions.hour.toStringAsFixed(2)),
        'weather': g.conditions.weather.name,
        'hit': g.lastHit?.name ?? '',
        'beach': g.beachName ?? '',
        'drowned': g.car.drowned,
        'before': (g.lastHitSpeed * 2.237).round(),
        'film': double.parse(g.filmTime.toStringAsFixed(3)),
        'music': double.parse(g.audio.music.position.toStringAsFixed(3)),
        'tyres': [
          for (final v in g.tyreGaps) double.parse(v.toStringAsFixed(3)),
        ],
        'place': guid.currentPlace,
        'dest': _ui.destination?.name ?? '',
        'wrongWay': guid.wrongWay,
        'visited': _ui.visitedPlaces.length,
        'skip': _ui.offer?.toPlace.name ?? '',
        'scenic': _ui.scenic.drive?.slug ?? '',
        'slot': _ui.activeSlot + 1,
        'dented': g.damage.total > 0,
      }).toJS;
      globalContext['spikeInfo'] =
          'phase=${g.phase.name} s=${g.s.round()} mph=${(c.speed * 2.237).round()} gear=${c.gear} y=${c.position.y.toStringAsFixed(1)} tiles=${g.world.tileCount} patches=${g.world.patches.count} pending=${g.world.pending} cars=${g.traffic.cars.length} draws=${_scene.renderStats.latest?.counters.draws} submitted=${_scene.renderStats.latest?.counters.submitted} culled=${_scene.renderStats.latest?.counters.culled} ${g.costs.entries.map((e) => '${e.key}=${e.value.toStringAsFixed(2)}').join(' ')} level=${_step.name} cap=${_pace.limit?.round()} screen=${_pace.refresh > 0 ? (1 / _pace.refresh).round() : 0} held=${_scene.pacedFrameCount} aa=${_scene.effectiveAntiAliasingMode.name} scale=${(_scene.renderScale * _scene.adaptiveRenderScale).toStringAsFixed(2)} tier=${_scene.effectiveRenderQualityTier.name} shaders=${_scene.renderStats.latest?.pipelineCacheSize} encode=${_scene.renderStats.latest?.cpuMicros} ${_passes()}'
              .toJS;
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = _game;
    final pixels =
        MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    if (pixels != _pixels) {
      _pixels = pixels;
      _pace.resized(pixels.width * pixels.height);
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerHover: (_) => g?.pointerMoved(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (g != null)
            Listener(
              onPointerSignal: (e) {
                if (e is PointerScrollEvent) {
                  g.photoZoom = (g.photoZoom * (1 + e.scrollDelta.dy * .001))
                      .clamp(.45, 9);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (_) => g.camera.held = true,
                onScaleUpdate: (d) {
                  g.look(
                    -d.focalPointDelta.dx * .004,
                    d.focalPointDelta.dy * .003,
                  );
                  if (d.scale != 1) {
                    g.photoZoom = (g.photoZoom / (1 + (d.scale - 1) * .05))
                        .clamp(.45, 9);
                  }
                },
                onScaleEnd: (_) => g.camera.held = g.phase == Phase.photo,
                child: RepaintBoundary(
                  key: _picture,
                  child: SceneView(
                    _scene,
                    cameraBuilder: (_) => g.shot(),
                    onTick: _tick,
                    maxFrameRate: _pace.limit,
                    webPresentation: _trial?.domCanvas ?? false
                        ? ScenePresentation.domCanvas
                        : ScenePresentation.flutterCanvas,
                  ),
                ),
              ),
            ),
          if (g != null)
            IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: g.fade,
                builder: (_, v, _) => v <= 0
                    ? const SizedBox.shrink()
                    : ColoredBox(
                        color: const Color(0xFF16262B).withValues(alpha: v),
                      ),
              ),
            ),
          if (_ask['bare'] != '1') GameUi(model: _ui),
        ],
      ),
    );
  }
}
