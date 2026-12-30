part of 'game_ui.dart';

/// Shown over the road while the speed check drives.
class _SpeedLeft extends StatelessWidget {
  const _SpeedLeft(this.seconds);
  final int seconds;

  @override
  Widget build(BuildContext context) => _Plate(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Text(
        'Checking speed: $seconds seconds left',
        style: _type(_compact(context) ? 16 : 18, color: Coast.white),
      ),
    ),
  );
}

/// What the speed check found, with a button to copy it.
class _SpeedSheet extends StatefulWidget {
  const _SpeedSheet(this.model);
  final GameUiModel model;

  @override
  State<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<_SpeedSheet> {
  bool _copied = false, _failed = false;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: widget.model.speedReport!.text),
      );
      _failed = false;
      _copied = true;
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model, compact = _compact(context);
    final report = model.speedReport;
    if (report == null) return const SizedBox.shrink();
    final size = compact ? 15.0 : 18.0;
    return _Sheet(
      title: 'Speed check',
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            TextButton(
              style: _button(dark: true, fill: Coast.sign),
              onPressed: _copy,
              child: Text(_copied ? 'Copied' : 'Copy'),
            ),
            TextButton(
              style: _button(),
              onPressed: model.onRetry,
              child: const Text('Check again'),
            ),
          ],
        ),
      ),
      children: [
        for (final (name, value) in report.rows)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 8,
              vertical: compact ? 5 : 8,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(name, style: _type(size, color: Coast.muted)),
                ),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: Text(value, style: _type(size))),
              ],
            ),
          ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.all(8),
            child: SelectableText(report.text, style: _type(size)),
          ),
      ],
    );
  }
}
