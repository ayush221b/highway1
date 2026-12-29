part of 'game_ui.dart';

class _Photo extends StatefulWidget {
  const _Photo(this.model);
  final GameUiModel model;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> with SingleTickerProviderStateMixin {
  bool _hidden = false, _saving = false;
  String? _status;
  final _camera = FocusNode();
  late final _HeldKeys _keys;

  @override
  void initState() {
    super.initState();
    _keys = _HeldKeys(
      this,
      {
        for (final k in [_left, _right, _up, _down, _plus, _minus]) ...k,
      },
      (held, dt) => widget.model.onPhotoMove?.call(
        (held(_right) - held(_left)) * 1.3 * dt,
        (held(_up) - held(_down)) * .7 * dt,
        math.exp((held(_minus) - held(_plus)) * 1.2 * dt),
      ),
    );
  }

  static final _left = {LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.keyA};
  static final _right = {
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.keyD,
  };
  static final _up = {LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.keyW};
  static final _down = {LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.keyS};

  @override
  void dispose() {
    _keys.dispose();
    _camera.dispose();
    super.dispose();
  }

  void _hide(bool value) {
    setState(() => _hidden = value);
    // The button that was selected may just have gone.
    _camera.requestFocus();
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (_keys.key(e)) return KeyEventResult.handled;
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.keyH:
        _hide(!_hidden);
      // With a button selected by Tab, Enter presses that instead.
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when _camera.hasPrimaryFocus:
        unawaited(_save());
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _save() async {
    if (_saving) return;
    final save = widget.model.onSavePicture;
    if (save == null) return;
    setState(() => _saving = true);
    _camera.requestFocus();
    // Let the scene render without any overlay before the host captures it.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      await save();
      _status = 'Picture saved';
    } catch (_) {
      _status = "Couldn't save the picture. Try again.";
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final wide = !model.touch && MediaQuery.sizeOf(context).width >= 700;
    Widget button(String title, String key) => wide
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              const SizedBox(width: 10),
              Opacity(opacity: .7, child: Text(key)),
            ],
          )
        : Text(title);
    return Focus(
      focusNode: _camera,
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: _key,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_hidden && !_saving)
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerUp: (_) => _hide(false),
            ),
          if (!_saving && !_hidden) ...[
            Positioned(
              left: 16,
              top: 16,
              right: 16,
              child: Row(
                children: [
                  TextButton(
                    onPressed: model.back,
                    style: _button(dark: true, hover: true, fill: Coast.ink),
                    child: button('Back', 'Esc'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _Plate(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Text(
                            _status ??
                                (wide
                                    ? 'Arrow keys or drag to move the camera   ·   + and − or scroll to zoom'
                                    : 'Free camera   ·   Drag to move, scroll or pinch to zoom'),
                            style: _type(17, color: Coast.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => _hide(true),
                    style: _button(dark: true, hover: true, fill: Coast.ink),
                    child: button('Hide controls', 'H'),
                  ),
                  TextButton.icon(
                    onPressed: model.onSavePicture == null ? null : _save,
                    style: _button(fill: Coast.white, hover: true),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: button('Save picture', 'Enter'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
