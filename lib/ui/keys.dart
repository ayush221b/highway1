part of 'game_ui.dart';

/// An arrow key. The selected control is asked first; it returns true when it
/// used the key itself, as a volume setting does with left and right.
class _Arrow extends Intent {
  const _Arrow(this.to);
  final TraversalDirection to;

  bool get vertical =>
      to == TraversalDirection.up || to == TraversalDirection.down;
  bool get onward =>
      to == TraversalDirection.down || to == TraversalDirection.right;
}

/// Says which control a screen starts on: the lowest rank, then the first.
/// Anything unmarked is rank 1.
class _Rank extends StatelessWidget {
  const _Rank(this.rank, {this.hover = true, this.name, required this.child});
  final int rank;

  /// Whether pointing at it with the mouse selects it.
  final bool hover;
  final String? name;
  final Widget child;

  static _Rank? of(FocusNode node) =>
      node.context?.findAncestorWidgetOfExactType<_Rank>();

  @override
  Widget build(BuildContext context) => child;
}

/// Keeps exactly one control selected on every menu, and moves that selection
/// with the arrow keys or the mouse. Enter presses it and Escape goes back.
///
/// Flutter's own arrow keys only scroll on the web, and nothing is selected
/// until someone finds Tab.
class _Keys extends StatefulWidget {
  const _Keys({required this.model, required this.child});
  final GameUiModel model;
  final Widget child;

  @override
  State<_Keys> createState() => _KeysState();
}

class _KeysState extends State<_Keys> {
  final _scope = FocusScopeNode(debugLabel: 'Menus');
  GameUiModel get model => widget.model;

  late UiScreen _screen;
  late int _depth;
  late bool _touch;

  /// False from the moment a screen changes until it has been drawn.
  bool _ready = false;

  /// What was selected on each screen still open underneath this one.
  final _left = <UiScreen, String>{};
  String? _restore;

  /// Where the selection last was, for when that control goes away.
  Rect? _rect;

  /// Keys pressed since this screen opened. One still held from before, like
  /// the accelerator during a crash, does nothing here.
  final _down = <LogicalKeyboardKey>{};

  static bool _isMenu(UiScreen screen) => switch (screen) {
    UiScreen.opening ||
    UiScreen.driving ||
    UiScreen.travel ||
    UiScreen.photo ||
    UiScreen.loading => false,
    _ => true,
  };
  bool get _menu => _isMenu(_screen);

  @override
  void initState() {
    super.initState();
    _screen = model.screen;
    _depth = model.depth;
    _touch = model.touch;
    model
      ..addListener(_changed)
      ..onPad = _pad;
    FocusManager.instance.addListener(_focusMoved);
    HardwareKeyboard.instance.addHandler(_strayKey);
    _whenDrawn();
  }

  @override
  void didUpdateWidget(_Keys old) {
    super.didUpdateWidget(old);
    if (old.model == model) return;
    old.model
      ..removeListener(_changed)
      ..onPad = null;
    model
      ..addListener(_changed)
      ..onPad = _pad;
    _left.clear();
    _changed();
  }

  @override
  void dispose() {
    model
      ..removeListener(_changed)
      ..onPad = null;
    FocusManager.instance.removeListener(_focusMoved);
    HardwareKeyboard.instance.removeHandler(_strayKey);
    _scope.dispose();
    super.dispose();
  }

  void _changed() {
    if (model.touch != _touch) {
      _touch = model.touch;
      // A finger needs no highlight.
      if (_touch) _scope.focusedChild?.unfocus();
    }
    final screen = model.screen, depth = model.depth;
    if (screen == _screen && depth == _depth) return;
    if (depth > _depth) {
      if (_ready && _selected != null) _left[_screen] = _label(_selected!);
      _restore = null;
    } else {
      _restore = depth < _depth ? _left.remove(screen) : null;
      if (_restore == null) _left.clear();
    }
    _screen = screen;
    _depth = depth;
    _rect = null;
    _down.clear();
    _whenDrawn();
  }

  /// How long this screen has been up.
  final _shown = Stopwatch()..start();

  void _whenDrawn() {
    _ready = false;
    _shown.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The focus manager tidies up after a frame. Let it finish first.
      scheduleMicrotask(() {
        if (!mounted) return;
        _ready = true;
        _settle();
      });
    });
  }

  void _focusMoved() {
    if (!mounted || !_ready) return;
    final at = _selected;
    if (at == null) {
      if (_menu && _scope.hasFocus) scheduleMicrotask(_settle);
      return;
    }
    _rect = at.rect;
    model.onSelected?.call(_label(at));
  }

  List<FocusNode> get _items => [
    for (final n in _scope.traversalDescendants)
      if (n.context?.findRenderObject() case RenderBox(
        attached: true,
        hasSize: true,
      ))
        n,
  ];

  FocusNode? get _selected {
    final at = _scope.focusedChild;
    return at != null && _items.contains(at) ? at : null;
  }

  /// The first words or named icon in a control.
  static String _label(FocusNode node) {
    final name = _Rank.of(node)?.name;
    if (name != null) return name;
    String? found;
    void look(Element e) {
      found ??= switch (e.widget) {
        final Text t => t.data,
        final Icon i => i.semanticLabel,
        final Tooltip t => t.message,
        _ => null,
      };
      if (found == null) e.visitChildElements(look);
    }

    node.context?.visitChildElements(look);
    return found ?? '';
  }

  /// Selects something if nothing is.
  void _settle() {
    if (!mounted || !_ready || !_menu || model.touch) return;
    final items = _items;
    if (items.isEmpty) return;
    final wanted = _restore, near = _rect?.center;
    _restore = null;
    if (wanted == null && _selected != null) return;
    double away(FocusNode n) => (n.rect.center - near!).distanceSquared;
    int rank(FocusNode n) => _Rank.of(n)?.rank ?? 1;
    final pick =
        items.where((n) => wanted != null && _label(n) == wanted).firstOrNull ??
        (near == null
            ? items.reduce((a, b) => rank(b) < rank(a) ? b : a)
            : items.reduce((a, b) => away(b) < away(a) ? b : a));
    _pick(pick);
  }

  void _pick(FocusNode n, {FocusNode? from, bool onward = true}) {
    n.requestFocus();
    if (_list(n) != null) {
      for (final edge in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(n.context!, alignmentPolicy: edge);
      }
    } else if (from != null) {
      // At the title or the buttons below a list: show that end of it, with
      // the words past its last control, so the next press carries on there.
      if (_page(from) case final p?) {
        p.jumpTo(onward ? p.maxScrollExtent : p.minScrollExtent);
      }
    }
  }

  /// The list a control is in, or the one the screen has.
  static ScrollPosition? _page(FocusNode n) {
    final all = PrimaryScrollController.maybeOf(n.context!)?.positions;
    return _list(n)?.position ?? (all?.length == 1 ? all!.single : null);
  }

  static ScrollableState? _list(FocusNode n) =>
      n.context!.findAncestorStateOfType<ScrollableState>();

  /// Whether a control is on screen rather than scrolled out of its list.
  static bool _shows(FocusNode n) {
    final box = _list(n)?.context.findRenderObject();
    if (box is! RenderBox) return true;
    final view = box.localToGlobal(Offset.zero) & box.size, r = n.rect;
    return math.min(view.bottom, r.bottom) - math.max(view.top, r.top) >
        math.min(view.height, r.height) * .5;
  }

  /// The nearest control that way, staying in a list until its end. Up and
  /// down take the nearest row first, so nothing off to one side is ever
  /// stepped over.
  FocusNode? _next(FocusNode at, _Arrow arrow) {
    final here = at.rect, list = _list(at);
    var found = <(FocusNode, Rect, double)>[];
    for (final n in _items) {
      if (n == at || _list(n) != list && !_shows(n)) continue;
      final r = n.rect, c = r.center;
      final gap = switch (arrow.to) {
        TraversalDirection.up when c.dy <= here.top => here.top - r.bottom,
        TraversalDirection.down when c.dy >= here.bottom => r.top - here.bottom,
        TraversalDirection.left when c.dx <= here.left => here.left - r.right,
        TraversalDirection.right when c.dx >= here.right => r.left - here.right,
        _ => null,
      };
      if (gap == null) continue;
      if (!arrow.vertical &&
          (r.top > here.bottom - 2 || r.bottom < here.top + 2)) {
        continue;
      }
      found.add((n, r, math.max(0, gap)));
    }
    if (found.isEmpty) return null;
    // More of the list may be hidden behind the buttons below it.
    final inside = found.where((f) => _list(f.$1) == list).toList();
    if (list != null && inside.isNotEmpty) found = inside;
    final nearest = found.map((f) => f.$3).reduce(math.min);
    final row = [
      for (final f in found)
        if (f.$3 <= nearest + (arrow.vertical ? 10 : 0)) f,
    ];
    if (!arrow.vertical) return row.first.$1;
    final below = [
      for (final f in row)
        if (f.$2.left < here.right && f.$2.right > here.left) f,
    ];
    return below.isEmpty
        ? row.reduce((a, b) => b.$2.left < a.$2.left ? b : a).$1
        : below
              .reduce(
                (a, b) =>
                    (b.$2.left - here.left).abs() <
                        (a.$2.left - here.left).abs()
                    ? b
                    : a,
              )
              .$1;
  }

  void _move(_Arrow arrow) {
    final at = _selected;
    if (at == null) return _settle();
    if (Actions.maybeInvoke(at.context!, arrow) == true) return;
    if (arrow.vertical && !_shows(at)) {
      // The wheel has moved the list on. Carry on from what is in view.
      final seen = [
        for (final n in _items)
          if (_list(n) == _list(at) && _shows(n)) n,
      ]..sort((a, b) => a.rect.top.compareTo(b.rect.top));
      if (seen.isNotEmpty) {
        return _pick(arrow.onward ? seen.first : seen.last);
      }
      if (_scroll(at, arrow.onward)) return;
    }
    if (_next(at, arrow) case final n?) {
      return _pick(n, from: at, onward: arrow.onward);
    }
    if (!arrow.vertical || _scroll(at, arrow.onward)) return;
    final items = _items;
    _pick(
      arrow.onward ? items.first : items.last,
      from: at,
      onward: !arrow.onward,
    );
  }

  /// Scrolls the page of words around [at]. False when it is already at the end.
  bool _scroll(FocusNode at, bool onward, [double share = .4]) {
    final p = _page(at);
    if (p == null || (onward ? p.extentAfter : p.extentBefore) < 1) {
      return false;
    }
    final by = p.viewportDimension * (onward ? share : -share);
    unawaited(
      p.animateTo(
        (p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      ),
    );
    return true;
  }

  void _jump(_Arrow arrow) {
    final at = _selected;
    if (at == null) return _settle();
    var to = at;
    for (var i = 0; i < 6; i++) {
      final n = _next(to, arrow);
      if (n == null || _list(n) != _list(at)) break;
      to = n;
    }
    if (to != at) return _pick(to);
    _scroll(at, arrow.onward, .8);
  }

  void _input(String how) {
    if (model.input == how) return;
    model.input = how;
    model.log?.event('input', {'how': how, 'screen': _screen.name});
  }

  /// Catches keys when the browser has left nothing here focused.
  bool _strayKey(KeyEvent e) {
    if (_scope.hasFocus) return false;
    _scope.requestFocus();
    return _key(e) == KeyEventResult.handled;
  }

  KeyEventResult _key(KeyEvent e) {
    const done = KeyEventResult.handled, pass = KeyEventResult.ignored;
    final key = e.logicalKey, menu = _menu, screen = _screen;
    if (e is KeyUpEvent) {
      _down.remove(key);
      return pass;
    }
    // Leave the browser its own shortcuts.
    final board = HardwareKeyboard.instance;
    if (board.isMetaPressed ||
        menu && (board.isControlPressed || board.isAltPressed)) {
      return pass;
    }
    // The key that closed the last screen must not act on this one.
    if (!_ready) return menu ? done : pass;
    final fresh = e is KeyDownEvent;
    if (fresh) {
      _down.add(key);
      _input('keys');
      model.useTouch(false);
    } else if (!_down.contains(key)) {
      return menu ? done : pass;
    }

    final driving = screen == UiScreen.driving;
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace && menu) {
      if (!menu && !driving && screen != UiScreen.photo) return pass;
      if (fresh && screen != UiScreen.start) model.back();
      return done;
    }
    if (key == LogicalKeyboardKey.keyM &&
        (driving ||
            screen == UiScreen.atlas ||
            screen == UiScreen.pause ||
            screen == UiScreen.start)) {
      if (fresh) model.toggleAtlas();
      return done;
    }
    if (driving && fresh && key == LogicalKeyboardKey.keyP) {
      model
        ..pause()
        ..open(UiScreen.photo);
      return done;
    }
    if (driving &&
        fresh &&
        key == LogicalKeyboardKey.keyJ &&
        model.offer != null) {
      model.skipToNextPlace();
      return done;
    }
    if (!menu) return pass;

    switch (key) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.keyW:
        _move(const _Arrow(TraversalDirection.up));
      case LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.keyS:
        _move(const _Arrow(TraversalDirection.down));
      case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.keyA:
        _move(const _Arrow(TraversalDirection.left));
      case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.keyD:
        _move(const _Arrow(TraversalDirection.right));
      case LogicalKeyboardKey.pageUp:
        _jump(const _Arrow(TraversalDirection.up));
      case LogicalKeyboardKey.pageDown:
        _jump(const _Arrow(TraversalDirection.down));
      case LogicalKeyboardKey.home || LogicalKeyboardKey.end:
        final items = _items, end = key == LogicalKeyboardKey.end;
        if (items.isNotEmpty) _pick(end ? items.last : items.first);
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        // Space is the handbrake.
        if (!fresh || _sudden && key == LogicalKeyboardKey.space) break;
        _press();
      case LogicalKeyboardKey.tab when _selected == null:
        _settle();
      default:
        return pass;
    }
    return done;
  }

  /// These appear by themselves in the middle of driving.
  bool get _sudden => switch (_screen) {
    UiScreen.wrecked || UiScreen.result || UiScreen.scenicEnd => true,
    _ => false,
  };

  void _press() {
    if (_selected case final at?) {
      Actions.maybeInvoke(at.context!, const ActivateIntent());
    } else {
      _settle();
    }
  }

  /// A button on a gamepad, pressed anywhere but on the road.
  void _pad(PadKey key) {
    _input('pad');
    model.useTouch(false);
    if (!_ready) return;
    if (_screen == UiScreen.opening) return model.pressAnyKey();
    if (key == PadKey.back) {
      if (_menu && _screen != UiScreen.start || _screen == UiScreen.photo) {
        model.back();
      }
      return;
    }
    if (!_menu) return;
    switch (key) {
      case PadKey.up:
        _move(const _Arrow(TraversalDirection.up));
      case PadKey.down:
        _move(const _Arrow(TraversalDirection.down));
      case PadKey.left:
        _move(const _Arrow(TraversalDirection.left));
      case PadKey.right:
        _move(const _Arrow(TraversalDirection.right));
      case PadKey.press:
        // The handbrake is the same button.
        if (!_sudden || _shown.elapsedMilliseconds > 700) _press();
      case PadKey.back:
    }
  }

  void _point(Offset at) {
    if (!_menu || !_ready || model.touch) return;
    for (final n in _items) {
      if (n.rect.contains(at) && (_Rank.of(n)?.hover ?? true)) {
        final box = _list(n)?.context.findRenderObject();
        // Scrolled away under the title or the buttons below.
        if (box is RenderBox && !box.size.contains(box.globalToLocal(at))) {
          continue;
        }
        if (n != _scope.focusedChild) n.requestFocus();
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) {
      final touch = e.kind == PointerDeviceKind.touch;
      _input(touch ? 'touch' : 'mouse');
      model.useTouch(touch);
      _point(e.position);
    },
    onPointerHover: (e) {
      // A list moving under a still mouse must not change the selection.
      if (e.delta != Offset.zero) _point(e.position);
    },
    child: FocusScope(
      node: _scope,
      autofocus: true,
      onKeyEvent: (_, e) => _key(e),
      child: widget.child,
    ),
  );
}

/// Keys that act for as long as they are held down.
class _HeldKeys {
  _HeldKeys(TickerProvider vsync, this.keys, this.move) {
    _ticker = vsync.createTicker(_tick);
    // A key let go in another window never tells this one.
    _life = AppLifecycleListener(onInactive: _held.clear, onHide: _held.clear);
  }

  final Set<LogicalKeyboardKey> keys;

  /// Called each frame with a way to ask about a key, and the seconds passed.
  final void Function(double Function(Set<LogicalKeyboardKey>) held, double dt)
  move;

  late final Ticker _ticker;
  late final AppLifecycleListener _life;
  final _held = <LogicalKeyboardKey>{};
  Duration _at = Duration.zero;

  bool key(KeyEvent e) {
    final key = e.logicalKey;
    if (e is KeyUpEvent) {
      _held.remove(key);
      return false;
    }
    final board = HardwareKeyboard.instance;
    if (!keys.contains(key) || board.isMetaPressed || board.isControlPressed) {
      return false;
    }
    if (e is KeyDownEvent) {
      _held.add(key);
      if (!_ticker.isActive) {
        _at = Duration.zero;
        unawaited(_ticker.start());
      }
    }
    return true;
  }

  void _tick(Duration at) {
    if (_held.isEmpty) return _ticker.stop();
    // Even a tap should move something.
    final dt = _at == Duration.zero ? 1 / 60 : (at - _at).inMicroseconds / 1e6;
    _at = at;
    move((k) => k.any(_held.contains) ? 1 : 0, math.min(dt, .1));
  }

  void dispose() {
    _ticker.dispose();
    _life.dispose();
  }
}

final _plus = {
  LogicalKeyboardKey.equal,
  LogicalKeyboardKey.add,
  LogicalKeyboardKey.numpadAdd,
};
final _minus = {
  LogicalKeyboardKey.minus,
  LogicalKeyboardKey.underscore,
  LogicalKeyboardKey.numpadSubtract,
};
