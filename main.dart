import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ===================== THEME =====================
// Palette 1 (dark navy / slate / green / mint) + Palette 2 (purple / mauve / peach / yellow)
const cream = Color(0xFF202735);   // page background (dark navy)
const slate = Color(0xFF384360);   // slate blue
const shadowC = Color(0xFF384360); // offset shadows
const paper = Color(0xFF522C60);   // cards (deep purple)
const mauve = Color(0xFF85446E);
const ink = Color(0xFFE0F8C7);     // borders + text (mint)
const green = Color(0xFFB6D894);
const red = Color(0xFFF0A57A);     // accent (peach)
const tipBlue = Color(0xFFFFD48C); // tip/info boxes (yellow)
const onAccent = Color(0xFF202735); // dark text on peach/yellow/mint
const muted = Color(0xFFDCC9DF);   // secondary text
const outline = Color(0xFF202735); // dark outlines inside the mouth drawings
const skin = Color(0xFFF6CDAF);
const lipRed = Color(0xFFD9545A);
const mouthDark = Color(0xFF4A171B);

void main() => runApp(const LipSyncAssistant());

class LipSyncAssistant extends StatelessWidget {
  const LipSyncAssistant({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Lip Sync Assistant',
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: cream,
          colorScheme: ColorScheme.fromSeed(seedColor: red, brightness: Brightness.dark),
          textTheme: ThemeData.dark().textTheme.apply(bodyColor: ink, displayColor: ink),
        ),
        home: const MainScreen(),
      );
}

// ===================== MODEL =====================
enum Viseme { ai, e, o, u, mbp, fv, l, wq, rest }

extension VisemeX on Viseme {
  String get label => const {
        Viseme.ai: 'A/I', Viseme.e: 'E', Viseme.o: 'O', Viseme.u: 'U', Viseme.mbp: 'M/B/P',
        Viseme.fv: 'F/V', Viseme.l: 'L', Viseme.wq: 'W/Q', Viseme.rest: 'Rest',
      }[this]!;
  Color get color => const {
        Viseme.ai: Color(0xFFFF6B57), Viseme.e: Color(0xFFF0B030), Viseme.o: Color(0xFF55AAFF),
        Viseme.u: Color(0xFFB088F0), Viseme.mbp: Color(0xFF66708F), Viseme.fv: Color(0xFF55C878),
        Viseme.l: Color(0xFF1FD0D0), Viseme.wq: Color(0xFFF088CC), Viseme.rest: Color(0xFFD8D0C0),
      }[this]!;
  String get hint => const {
        Viseme.ai: 'Mouth wide open, jaw dropped. "father", "my".',
        Viseme.e: 'Lips stretched wide, teeth close together. "see", "bed".',
        Viseme.o: 'Lips rounded, jaw dropped. Hold on long vowels.',
        Viseme.u: 'Small tight circle. "you", "moon".',
        Viseme.mbp: 'Lips pressed together. "mom", "baby", "pop".',
        Viseme.fv: 'Top teeth touch the lower lip. "five", "very".',
        Viseme.l: 'Tongue tip lifts behind the top teeth. "love", "all".',
        Viseme.wq: 'Tiny pucker. "water", "queen".',
        Viseme.rest: 'Keep the mouth still between phrases.',
      }[this]!;
  String get examples => const {
        Viseme.ai: '"father", "my", "cat"', Viseme.e: '"see", "bed", "me"', Viseme.o: '"go", "no", "door"',
        Viseme.u: '"you", "moon", "too"', Viseme.mbp: '"mom", "baby", "pop"', Viseme.fv: '"five", "very", "off"',
        Viseme.l: '"love", "all", "light"', Viseme.wq: '"water", "queen", "wow"', Viseme.rest: '(silence)',
      }[this]!;
}

const kSampleMs = 20; // one amplitude sample every 20 ms

class Session {
  String name;
  int durationMs;
  int fps;
  List<double> samples; // dBFS values
  Map<int, Viseme> keys;
  DateTime date;
  Session(this.name, this.durationMs, this.fps, this.samples, this.keys, this.date);
}

final ValueNotifier<List<Session>> sessions = ValueNotifier([]);

String fmt(int ms) {
  final m = ms ~/ 60000, s = (ms ~/ 1000) % 60, r = ms % 1000;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.${r.toString().padLeft(3, '0')}';
}

// ===================== ANALYSIS (Approach A: amplitude) =====================
Map<int, Viseme> analyze(List<double> samples, int durationMs, int fps) {
  final frames = (durationMs / 1000 * fps).ceil();
  if (frames == 0 || samples.isEmpty) return {0: Viseme.rest};

  final db = List<double>.generate(frames, (f) {
    final i = ((f / fps * 1000) / kSampleMs).floor().clamp(0, samples.length - 1);
    return samples[i];
  });

  // Lift quiet clips so the loudest frame sits at -6 dBFS
  final peak = db.reduce(max);
  final lift = peak < -6 ? -6 - peak : 0.0;

  Viseme shape(double d) {
    final level = (((d + lift) + 50) / 50).clamp(0.0, 1.0);
    if (level < 0.15) return Viseme.rest;
    if (level < 0.4) return Viseme.e;
    if (level < 0.7) return Viseme.o;
    return Viseme.ai;
  }

  final shapes = db.map(shape).toList();

  // Hold every shape for at least 2 frames
  var run = 1;
  for (var f = 1; f < frames; f++) {
    if (shapes[f] != shapes[f - 1]) {
      if (run < 2) {
        shapes[f] = shapes[f - 1];
        run++;
      } else {
        run = 1;
      }
    } else {
      run++;
    }
  }

  // Keys only where the shape changes, moved 1 frame earlier (anticipation)
  final keys = <int, Viseme>{};
  for (var f = 0; f < frames; f++) {
    if (f == 0 || shapes[f] != shapes[f - 1]) keys[max(0, f - 1)] = shapes[f];
  }
  keys.putIfAbsent(0, () => shapes[0]);
  return keys;
}

Viseme visemeAt(Map<int, Viseme> keys, int frame) {
  final sorted = keys.keys.toList()..sort();
  var v = keys[sorted.first]!;
  for (final k in sorted) {
    if (k <= frame) v = keys[k]!;
  }
  return v;
}

// ===================== SHARED WIDGETS =====================
class Box extends StatelessWidget {
  final Widget child;
  final Color color;
  final EdgeInsets padding;
  final double radius;
  const Box({super.key, required this.child, this.color = paper, this.padding = const EdgeInsets.all(18), this.radius = 22});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 6, bottom: 6),
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: ink, width: 2),
          boxShadow: const [BoxShadow(color: shadowC, offset: Offset(6, 6))],
        ),
        child: child,
      );
}

class BrutalButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color, textColor;
  final VoidCallback? onTap;
  const BrutalButton(this.label, {super.key, this.icon, this.color = paper, this.textColor = ink, this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 54,
          margin: const EdgeInsets.only(right: 5, bottom: 5),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: ink, width: 2),
            boxShadow: color == paper ? null : const [BoxShadow(color: shadowC, offset: Offset(4, 4))],
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (icon != null) ...[Icon(icon, color: textColor, size: 20), const SizedBox(width: 8)],
            Text(label, style: TextStyle(color: textColor, fontWeight: FontWeight.w800, fontSize: 16)),
          ]),
        ),
      );
}

class Kicker extends StatelessWidget {
  final String text;
  const Kicker(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(text,
      style: const TextStyle(color: red, fontFamily: 'monospace', fontWeight: FontWeight.bold, letterSpacing: 2, fontSize: 13));
}

class Heading extends StatelessWidget {
  final String text;
  const Heading(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, height: 1.1));
}

class FpsToggle extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const FpsToggle(this.value, this.onChanged, {super.key});
  @override
  Widget build(BuildContext context) => Row(children: [
        for (final f in [24, 30]) ...[
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(f),
              child: Container(
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: value == f ? red : paper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ink, width: 2),
                ),
                child: Text('$f fps', style: TextStyle(color: value == f ? onAccent : ink, fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ),
          ),
          if (f == 24) const SizedBox(width: 10),
        ]
      ]);
}

// ===================== MOUTH VIEW (PNG lips) =====================
class MouthView extends StatelessWidget {
  final Viseme v;
  final double width;
  const MouthView(this.v, {super.key, required this.width});
  @override
  Widget build(BuildContext context) => Container(
        width: width,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(width * 0.08),
          border: Border.all(color: outline, width: 2.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: AspectRatio(
          aspectRatio: 1440 / 1000,
          child: Image.asset(
            'asset/${v.name}.png',
            fit: BoxFit.contain,
            gaplessPlayback: true, // avoids flicker when the shape changes during playback
          ),
        ),
      );
}

// ===================== MAIN SCREEN (bottom nav) =====================
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int tab = 0;
  final navKey = GlobalKey<NavigatorState>();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final v in Viseme.values) {
      precacheImage(AssetImage('asset/${v.name}.png'), context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = const [
      [Icons.movie_creation_outlined, 'Sessions'],
      [Icons.menu_book_outlined, 'Learn'],
      [Icons.info_outline, 'About'],
    ];
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(index: tab, children: [
          Navigator(key: navKey, onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const SessionsPage())),
          const LearnPage(),
          const AboutPage(),
        ]),
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(color: paper, border: Border(top: BorderSide(color: ink, width: 2))),
        child: SafeArea(
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i == 0 && tab == 0) navKey.currentState?.popUntil((r) => r.isFirst);
                    setState(() => tab = i);
                  },
                  child: Container(
                    height: 64,
                    color: tab == i ? red : Colors.transparent,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(items[i][0] as IconData, color: tab == i ? onAccent : muted),
                      const SizedBox(height: 2),
                      Text(items[i][1] as String,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tab == i ? onAccent : muted)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

// ===================== SESSIONS PAGE =====================
class SessionsPage extends StatelessWidget {
  const SessionsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: ListView(padding: const EdgeInsets.all(22), children: [
          const Kicker('LIP SYNC ASSISTANT'),
          const SizedBox(height: 4),
          const Heading('My Sessions'),
          const SizedBox(height: 14),
          const Text('Record a voice line, get a timed mouth-shape track, and copy the keys into your animation.',
              style: TextStyle(fontSize: 16, height: 1.5)),
          const SizedBox(height: 20),
          BrutalButton('New Session', icon: Icons.add, color: red, textColor: onAccent,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NewSessionPage()))),
          const SizedBox(height: 20),
          ValueListenableBuilder<List<Session>>(
            valueListenable: sessions,
            builder: (context, list, _) {
              if (list.isEmpty) return const Text('No sessions yet. Tap New Session to record one.');
              return Column(children: [
                for (final s in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GestureDetector(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SessionDetailPage(s))),
                      child: Box(
                        padding: EdgeInsets.zero,
                        child: Row(children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                                const SizedBox(height: 4),
                                Text('${fmt(s.durationMs)}  ·  ${s.fps} fps  ·  ${s.keys.length} keys  ·  '
                                    '${s.date.month}/${s.date.day}/${s.date.year}',
                                    style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                              ]),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => sessions.value = List.of(list)..remove(s),
                          ),
                        ]),
                      ),
                    ),
                  ),
              ]);
            },
          ),
        ]),
      );
}

// ===================== NEW SESSION =====================
class NewSessionPage extends StatefulWidget {
  const NewSessionPage({super.key});
  @override
  State<NewSessionPage> createState() => _NewSessionPageState();
}

class _NewSessionPageState extends State<NewSessionPage> {
  bool recording = false, consent = false, ready = false;
  int elapsedMs = 0, fps = 24;
  final samples = <double>[];
  Timer? timer;
  late final TextEditingController name;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    final h = n.hour % 12 == 0 ? 12 : n.hour % 12;
    name = TextEditingController(
        text: 'Line $h:${n.minute.toString().padLeft(2, '0')}:${n.second.toString().padLeft(2, '0')} ${n.hour >= 12 ? 'PM' : 'AM'}');
  }

  @override
  void dispose() {
    timer?.cancel();
    name.dispose();
    super.dispose();
  }

  void toggleRecord() {
    if (!consent) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please confirm the speaker gave consent.')));
      return;
    }
    if (recording) {
      timer?.cancel();
      setState(() { recording = false; ready = true; });
      return;
    }
    samples.clear();
    elapsedMs = 0;
    setState(() { recording = true; ready = false; });
    final rnd = Random();
    timer = Timer.periodic(const Duration(milliseconds: kSampleMs), (_) {
      elapsedMs += kSampleMs;
      // TODO: replace with real mic levels, e.g. the `record` package's onAmplitudeChanged (returns dBFS)
      final t = elapsedMs / 1000;
      samples.add(-45 + 35 * (0.5 + 0.5 * sin(t * 6)) * (0.6 + 0.4 * rnd.nextDouble()));
      setState(() {});
    });
  }

  void saveAndAnalyze() {
    final s = Session(name.text, elapsedMs, fps, List.of(samples), analyze(samples, elapsedMs, fps), DateTime.now());
    sessions.value = [s, ...sessions.value];
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => SessionDetailPage(s)));
  }

  @override
  Widget build(BuildContext context) {
    final frames = (elapsedMs / 1000 * fps).floor();
    return Scaffold(
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Kicker('STEP 1 · RECORD'),
        const Heading('New Session'),
        const SizedBox(height: 14),
        Box(
          child: Column(children: [
            Text(fmt(elapsedMs), style: const TextStyle(fontSize: 54, fontWeight: FontWeight.w900, fontFamily: 'monospace')),
            Text(recording ? 'Recording…' : ready ? 'Clip ready' : 'Tap the mic to start', style: const TextStyle(color: muted)),
            const SizedBox(height: 18),
            GestureDetector(
              onTap: toggleRecord,
              child: Container(
                width: 120, height: 120,
                decoration: BoxDecoration(
                  color: recording ? red : const Color(0xFFFFD48C),
                  shape: BoxShape.circle,
                  border: Border.all(color: ink, width: 2),
                  boxShadow: const [BoxShadow(color: shadowC, offset: Offset(5, 5))],
                ),
                child: Icon(recording ? Icons.stop : Icons.mic_none, color: onAccent, size: 52),
              ),
            ),
            const SizedBox(height: 22),
            Row(children: [
              Checkbox(value: consent, activeColor: red, checkColor: onAccent, onChanged: (v) => setState(() => consent = v ?? false)),
              const Expanded(child: Text('The speaker gave consent to be recorded')),
            ]),
            Align(alignment: Alignment.centerLeft, child: Text('Mic permission: ${ready ? 'granted' : 'not asked'}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
          ]),
        ),
        const SizedBox(height: 10),
        BrutalButton('Import audio', icon: Icons.upload, onTap: () {
          // TODO: file_picker + decode audio to dBFS samples
        }),
        if (ready) ...[
          const SizedBox(height: 14),
          Box(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Step 2 · Analyze', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
              const SizedBox(height: 16),
              const Text('Session name', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              TextField(
                controller: name,
                decoration: InputDecoration(
                  filled: true, fillColor: cream,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: ink, width: 2)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: ink, width: 2)),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Frame rate', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              FpsToggle(fps, (f) => setState(() => fps = f)),
              const SizedBox(height: 6),
              Text('${(elapsedMs / 1000).toStringAsFixed(2)} s × $fps fps = $frames frames', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: tipBlue, borderRadius: BorderRadius.circular(14)),
                child: const Text.rich(TextSpan(style: TextStyle(color: onAccent), children: [
                  TextSpan(text: 'Method: amplitude (volume → mouth-open level)\n', style: TextStyle(fontWeight: FontWeight.w800)),
                  TextSpan(text: 'It cannot tell vowels apart (O vs. E) or detect M/B/P, F/V or L, and background noise opens the mouth. You can fix keys by hand afterwards. Audio stays on this device.'),
                ])),
              ),
              const SizedBox(height: 14),
              BrutalButton('Save & Analyze →', color: red, textColor: onAccent, onTap: saveAndAnalyze),
            ]),
          ),
        ],
      ]),
    );
  }
}

// ===================== SESSION DETAIL =====================
class SessionDetailPage extends StatefulWidget {
  final Session session;
  const SessionDetailPage(this.session, {super.key});
  @override
  State<SessionDetailPage> createState() => _SessionDetailPageState();
}

class _SessionDetailPageState extends State<SessionDetailPage> {
  int timeMs = 0;
  bool playing = false;
  double speed = 0.5;
  Timer? timer;
  static const double frameW = 24;

  Session get s => widget.session;
  int get frame => (timeMs / 1000 * s.fps).floor();
  int get totalFrames => max(1, (s.durationMs / 1000 * s.fps).ceil());

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void togglePlay() {
    if (playing) {
      timer?.cancel();
      setState(() => playing = false);
      return;
    }
    if (timeMs >= s.durationMs) timeMs = 0;
    setState(() => playing = true);
    timer = Timer.periodic(const Duration(milliseconds: 16), (t) {
      timeMs += (16 * speed).round();
      if (timeMs >= s.durationMs) {
        timeMs = s.durationMs;
        t.cancel();
        playing = false;
      }
      setState(() {});
    });
  }

  void seekFrame(int f) => setState(() => timeMs = (f / s.fps * 1000).round().clamp(0, s.durationMs));

  void pickShape(int f) {
    showModalBottomSheet(
      context: context,
      backgroundColor: paper,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final v in Viseme.values)
            ActionChip(
              backgroundColor: v.color,
              label: Text(v.label, style: const TextStyle(fontWeight: FontWeight.bold, color: outline)),
              onPressed: () {
                setState(() => s.keys[f] = v);
                Navigator.pop(context);
              },
            ),
        ]),
      ),
    );
  }

  void changeFps(int f) {
    if (f == s.fps) return;
    setState(() {
      s.fps = f;
      s.keys = analyze(s.samples, s.durationMs, f); // resets hand edits
    });
  }

  void exportCsv() {
    final keys = s.keys.keys.toList()..sort();
    final b = StringBuffer('frame,time_s,viseme\n');
    for (final k in keys) {
      b.writeln('$k,${(k / s.fps).toStringAsFixed(3)},${s.keys[k]!.label}');
    }
    Clipboard.setData(ClipboardData(text: b.toString()));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Frame list copied to clipboard')));
  }

  @override
  Widget build(BuildContext context) {
    final v = visemeAt(s.keys, frame);
    final sorted = s.keys.keys.toList()..sort();
    return Scaffold(
      body: ListView(padding: const EdgeInsets.all(20), children: [
        GestureDetector(onTap: () => Navigator.pop(context), child: const Kicker('← SESSIONS')),
        const SizedBox(height: 4),
        Text(s.name, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
        const SizedBox(height: 12),
        Box(
          child: Column(children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: tipBlue, borderRadius: BorderRadius.circular(14)),
              child: Text.rich(TextSpan(style: TextStyle(color: onAccent), children: [
                const TextSpan(text: 'Tip: ', style: TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: '${v.label}: ${v.hint}'),
              ])),
            ),
            const SizedBox(height: 14),
            MouthView(v, width: 240),
            const SizedBox(height: 8),
            Text(v.label, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            flex: 5,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(16), border: Border.all(color: ink, width: 2)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Time', style: TextStyle(fontSize: 13)),
                Text(fmt(timeMs), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, fontFamily: 'monospace')),
              ]),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 4,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Frame @ ${s.fps} fps', style: const TextStyle(fontSize: 13, color: onAccent)),
                Text('$frame', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: onAccent, fontFamily: 'monospace')),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text('frame = floor(${(timeMs / 1000).toStringAsFixed(3)} × ${s.fps}) = $frame', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        Slider(
          value: s.durationMs == 0 ? 0 : timeMs / s.durationMs,
          activeColor: red,
          onChanged: (x) => setState(() => timeMs = (x * s.durationMs).round()),
        ),
        Row(children: [
          Expanded(child: BrutalButton('', icon: Icons.chevron_left, onTap: () => seekFrame(frame - 1))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: BrutalButton('', icon: playing ? Icons.pause : Icons.play_arrow_outlined, color: red, textColor: onAccent, onTap: togglePlay)),
          const SizedBox(width: 8),
          Expanded(child: BrutalButton('', icon: Icons.chevron_right, onTap: () => seekFrame(frame + 1))),
          const SizedBox(width: 8),
          Expanded(
            child: BrutalButton('${speed}×', onTap: () {
              const speeds = [0.25, 0.5, 1.0];
              setState(() => speed = speeds[(speeds.indexOf(speed) + 1) % speeds.length]);
            }),
          ),
        ]),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Viseme timeline', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          Text('frames 0-${totalFrames - 1}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
        const SizedBox(height: 8),
        Container(
          height: 100,
          decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(14), border: Border.all(color: ink, width: 2)),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: GestureDetector(
              onTapUp: (d) {
                final f = (d.localPosition.dx / frameW).floor().clamp(0, totalFrames - 1);
                seekFrame(f);
                pickShape(sorted.lastWhere((k) => k <= f, orElse: () => 0));
              },
              child: SizedBox(
                width: totalFrames * frameW,
                height: 100,
                child: Stack(children: [
                  for (var i = 0; i < sorted.length; i++)
                    Positioned(
                      left: sorted[i] * frameW,
                      width: ((i + 1 < sorted.length ? sorted[i + 1] : totalFrames) - sorted[i]) * frameW,
                      top: 0, height: 70,
                      child: Container(
                        color: s.keys[sorted[i]]!.color,
                        padding: const EdgeInsets.all(4),
                        child: Text('${s.keys[sorted[i]]!.label}\n${sorted[i]}', style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: outline)),
                      ),
                    ),
                  for (var f = 0; f < totalFrames; f += 6)
                    Positioned(left: f * frameW + 2, top: 76, child: Text('$f', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                  Positioned(left: frame * frameW, top: 0, bottom: 0, child: Container(width: 3, color: ink)),
                ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('Tap a key on the timeline to jump to it and change its shape.', style: TextStyle(color: muted)),
        const SizedBox(height: 14),
        const Text('Frame rate', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        FpsToggle(s.fps, changeFps),
        const SizedBox(height: 4),
        const Text('Changing the frame rate analyzes the clip again and resets hand edits.', style: TextStyle(fontSize: 12, color: muted)),
        const SizedBox(height: 14),
        BrutalButton('Export frame list (CSV)', icon: Icons.download, onTap: exportCsv),
      ]),
    );
  }
}

// ===================== LEARN =====================
class LearnPage extends StatefulWidget {
  const LearnPage({super.key});
  @override
  State<LearnPage> createState() => _LearnPageState();
}

class _LearnPageState extends State<LearnPage> {
  Viseme selected = Viseme.o;
  int tab = 0;
  static const tabs = ['Mouth chart', 'Lessons', 'Quiz', 'Glossary'];

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        const Kicker('LEARN'),
        const Heading('Lip sync basics'),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(16), border: Border.all(color: ink, width: 2)),
          clipBehavior: Clip.antiAlias,
          child: Row(children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => tab = i),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    color: tab == i ? red : Colors.transparent,
                    child: Text(tabs[i], style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tab == i ? onAccent : ink)),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        if (tab != 0)
          Box(child: Text('${tabs[tab]} coming soon.'))
        else ...[
          Box(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(selected.name, style: const TextStyle(fontSize: 13)),
                  Text(selected.label, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900)),
                ]),
                Container(width: 36, height: 36, decoration: BoxDecoration(color: selected.color, shape: BoxShape.circle, border: Border.all(color: ink, width: 2))),
              ]),
              const SizedBox(height: 10),
              Center(child: MouthView(selected, width: 250)),
              const SizedBox(height: 12),
              Text(selected.hint, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 4),
              Text(selected.examples, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              BrutalButton('Hear example words', icon: Icons.volume_up_outlined, onTap: () {
                // TODO: flutter_tts -> speak(selected.examples)
              }),
            ]),
          ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.95,
            children: [
              for (final v in Viseme.values)
                GestureDetector(
                  onTap: () => setState(() => selected = v),
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: paper, borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: ink, width: selected == v ? 3 : 2),
                    ),
                    child: Column(children: [
                      Expanded(child: FittedBox(child: MouthView(v, width: 120))),
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 3),
                        decoration: BoxDecoration(color: v.color, borderRadius: BorderRadius.circular(6)),
                        child: Text(v.label, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12, color: outline)),
                      ),
                    ]),
                  ),
                ),
            ],
          ),
        ],
      ]);
}

// ===================== ABOUT =====================
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  Widget bullets(List<String> items, {bool numbered = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('${numbered ? '${i + 1}.' : '•'}  ${items[i]}', style: const TextStyle(fontSize: 16, height: 1.4)),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        const Kicker('ABOUT'),
        const Heading('How it works'),
        const SizedBox(height: 14),
        Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Approach A: amplitude-based', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            const SizedBox(height: 12),
            bullets(const [
              'The clip is cut into slices, one per frame (1/24 or 1/30 s).',
              'The loudness of each slice is measured in dBFS and turned into a 0–1 level: (dB + 50) ÷ 50.',
              'Level under 0.15 → Rest, under 0.4 → E, under 0.7 → O, otherwise → A/I.',
              'Every shape is held for at least 2 frames, and keys are moved 1 frame earlier (anticipation).',
            ], numbered: true),
            const Text('Quiet clips are first lifted so their loudest frame sits at −6 dBFS.', style: TextStyle(color: muted)),
          ]),
        ),
        const SizedBox(height: 10),
        Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Limits', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            const SizedBox(height: 12),
            bullets(const [
              'It cannot tell vowels apart (O vs. E).',
              'It cannot detect M/B/P closures, F/V, L, U or W/Q. Set those keys by hand in the player.',
              'Background noise opens the mouth. Record in a quiet room.',
            ]),
          ]),
        ),
      ]);
}