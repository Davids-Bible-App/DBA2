import 'package:dba2/core.dart';
import 'package:dba2/ui/widgets/draggable_snap_sheet.dart';

import '../controllers/sleep_timer_controller.dart';

const _green = Color(0xFF4ADE80);
const _orange = Color(0xFFFB923C);

/// DEBUG: lets you set the seconds wheel by hand. Set to false for release.
const _debugSeconds = false;

/// Opens the timer in a bottom sheet.
void showSleepTimer(BuildContext context) {
  showModalSnapSheet(
    // backgroundColor: context.colorScheme.secondary,
    context: context,
    // isScrollControlled: true,
    positions: SnapPositions.sized(
      min: SheetSize.px(470),
      max: SheetSize.px(470),
    ),
    builder: (_) =>
        const Padding(padding: EdgeInsets.all(24), child: SleepTimerPanel()),
  );
}

class SleepTimerPanel extends StatefulWidget {
  const SleepTimerPanel({super.key});

  @override
  State<SleepTimerPanel> createState() => _SleepTimerPanelState();
}

class _SleepTimerPanelState extends State<SleepTimerPanel> {
  late final SleepTimerController _timer;
  bool _panelIsCurrent = false;

  @override
  void initState() {
    super.initState();
    _timer = context.read<SleepTimerController>();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final panelIsCurrent = TickerMode.valuesOf(context).enabled;
    if (_panelIsCurrent == panelIsCurrent) return;
    _panelIsCurrent = panelIsCurrent;
    _timer.setPanelVisible(panelIsCurrent);
  }

  @override
  void dispose() {
    _timer.setPanelVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<SleepTimerController>();
    final fg = Theme.of(context).colorScheme.onSurface;

    return Column(
      // mainAxisSize: MainAxisSize.min,

      children: [
        const Text(
          'Stop Audio After:',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _WheelColumn(
              label: 'HH',
              min: 0,
              max: 5,
              loop: false, // hours shouldn't wrap 5 -> 0
              value: t.dispH,
              enabled: t.editable,
              onChanged: t.setHours,
            ),
            const _Sep(),
            _WheelColumn(
              label: 'MM',
              min: 0,
              max: 59,
              value: t.dispM,
              enabled: t.editable,
              onChanged: t.setMinutes,
            ),
            const _Sep(),
            _WheelColumn(
              label: 'SS',
              min: 0,
              max: 59,
              value: t.dispS,
              enabled: _debugSeconds && t.editable,
              onChanged: _debugSeconds ? t.setSeconds : (_) {},
              // Turn steadily for the whole second, so it looks like a moving wheel
              stepDuration: const Duration(milliseconds: 500),
              stepCurve: Curves.decelerate,
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            t.isActive
                ? _TimerButton(
                    label: 'Stop',
                    color: _orange,
                    onTap: t.pauseTimer,
                  )
                : _TimerButton(
                    label: t.hasTime ? 'Resume' : 'Start',
                    color: _green,
                    onTap: t.begin,
                  ),
            const SizedBox(width: 14),
            _TimerButton(label: 'Reset', color: fg, onTap: t.reset),
          ],
        ),
      ],
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();
  @override
  Widget build(BuildContext context) => const Column(
    children: [
      SizedBox(
        height: 240,
        child: Center(
          child: Text(
            ':',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w300),
          ),
        ),
      ),
      SizedBox(height: 22), // matches the label height under the wheels
    ],
  );
}

// ---------- one drum-roll column (like ScrollColumn) ----------
class _WheelColumn extends StatefulWidget {
  const _WheelColumn({
    required this.label,
    required this.min,
    required this.max,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.loop = true,
    this.stepDuration = const Duration(milliseconds: 300),
    this.stepCurve = Curves.easeInOut,
  });
  final String label;
  final int min, max, value;
  final bool enabled;
  final ValueChanged<int> onChanged;

  /// Wrap around (59 -> 00) like a real picker.
  final bool loop;

  /// How long the wheel takes to move ONE step when the value changes.
  final Duration stepDuration;
  final Curve stepCurve;

  @override
  State<_WheelColumn> createState() => _WheelColumnState();
}

class _WheelColumnState extends State<_WheelColumn> {
  static const double _extent = 48;

  late final FixedExtentScrollController _ctrl;
  bool _programmatic = false; // true while WE move the wheel (not the user)
  int _animId = 0; // lets us ignore finished animations that were replaced

  int get _count => widget.max - widget.min + 1;

  /// Exact (fractional) position of the wheel, in "items".
  double get _position => _ctrl.hasClients
      ? _ctrl.offset / _extent
      : (widget.value - widget.min).toDouble();

  late final ValueNotifier<int> _centre; // the row currently in the middle

  @override
  void initState() {
    super.initState();
    final initial = widget.value - widget.min;
    _centre = ValueNotifier(initial);
    _ctrl = FixedExtentScrollController(initialItem: initial)
      ..addListener(_updateCentre);
  }

  void _updateCentre() {
    _centre.value = (_ctrl.offset / _extent).round();
  }

  @override
  void didUpdateWidget(_WheelColumn old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    // Wait until the build is finished before moving the wheel.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToValue());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _centre.dispose();
    super.dispose();
  }

  void _scrollToValue() {
    if (!mounted || !_ctrl.hasClients) return;

    final p = _position;
    final t = widget.value - widget.min;
    final n = _count;

    // Pick the nearest copy of the target, so 00 -> 59 is a single step back.
    final int target;
    if (widget.loop) {
      final cur = p.round();
      var delta = (t - cur) % n;
      if (delta > n / 2) delta -= n;
      target = cur + delta;
    } else {
      target = t;
    }

    // Already there (e.g. the user scrolled it themselves): do nothing.
    final distance = (target - p).abs();
    if (distance < 0.5) return;

    final isSingleStep = distance <= 1.5;
    final id = ++_animId;
    _programmatic = true;
    _ctrl
        .animateTo(
          target * _extent,
          duration: isSingleStep
              ? widget.stepDuration
              : const Duration(milliseconds: 450),
          curve: isSingleStep ? widget.stepCurve : Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (id == _animId) _programmatic = false;
        });
  }

  void _onChanged(int index) {
    final i = widget.loop ? index % _count : index;
    final v = i + widget.min;
    if (!_programmatic && widget.enabled && v != widget.value) {
      widget.onChanged(v);
    }
  }

  /// Distance (in items) from item [i] to the wheel's centre.
  double _distanceTo(int i, double pos) {
    var d = (i - pos).abs();
    if (widget.loop) {
      d = d % _count;
      if (d > _count / 2) d = _count - d;
    }
    return d;
  }

  /// Fixed shades: centre, one row away, two or more rows away.
  Color _colorFor(Color base, double d) {
    if (d < 0.5) return base;
    if (d < 1.5) return base.withValues(alpha: 0.55);
    return base.withValues(alpha: 0.33);
  }

  Widget _item(int i) {
    return ValueListenableBuilder<int>(
      valueListenable: _centre,
      builder: (context, centre, _) {
        final d = _distanceTo(i, centre.toDouble());
        final base = Theme.of(context).colorScheme.onSurface;
        return Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            style: DefaultTextStyle.of(context).style.copyWith(
              color: _colorFor(base, d),
              fontSize: 24,
              letterSpacing: 1.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            child: Text('${i + widget.min}'.padLeft(2, '0')),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 76,
          height: 240, // 5 rows x 48
          child: Stack(
            children: [
              IgnorePointer(
                ignoring: !widget.enabled,
                child: ListWheelScrollView.useDelegate(
                  controller: _ctrl,
                  itemExtent: _extent,
                  diameterRatio: 5, // large = looks flat
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: _onChanged,
                  childDelegate: widget.loop
                      ? ListWheelChildLoopingListDelegate(
                          children: List.generate(_count, _item),
                        )
                      : ListWheelChildBuilderDelegate(
                          childCount: _count,
                          builder: (_, i) => _item(i),
                        ),
                ),
              ),
              // centre-row highlight band
              Center(
                child: IgnorePointer(
                  child: Container(
                    height: _extent,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          widget.label,
          style: const TextStyle(fontSize: 10, letterSpacing: 1.4),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

// ---------- neumorphic button ----------
class _TimerButton extends StatelessWidget {
  const _TimerButton({
    required this.label,
    required this.color,
    required this.onTap,
  });
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
        decoration: BoxDecoration(
          color: context.colorScheme.secondary,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: dark ? Colors.black54 : const Color(0xFFB8BEC9),
              offset: const Offset(3, 3),
              blurRadius: 6,
            ),
            BoxShadow(
              color: dark ? Colors.white10 : Colors.white,
              offset: const Offset(-3, -3),
              blurRadius: 6,
            ),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            letterSpacing: .5,
          ),
        ),
      ),
    );
  }
}
