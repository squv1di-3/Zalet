// Синтезує власні звукові ефекти й музичні петлі ZALET (без чужих семплів).
// Запуск з кореня проєкту: dart run scripts/make_sounds.dart <шлях до ffmpeg.exe>
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const rate = 44100;
final _random = Random(7); // однаковий шум при кожному запуску

double noise() => _random.nextDouble() * 2 - 1;
double sine(double phase) => sin(2 * pi * phase);

Float64List buffer(double seconds) => Float64List((seconds * rate).round());

/// Додає у [out] звук [tone] (час у секундах від його початку), починаючи з [at].
/// Хвіст за кінцем буфера переноситься на початок, тож петля не клацає.
void add(Float64List out, double at, double seconds, double Function(double t) tone,
    {bool wrap = false}) {
  final first = (at * rate).round();
  for (var i = 0; i < (seconds * rate).round(); i++) {
    var j = first + i;
    if (j >= out.length) {
      if (!wrap) return;
      j %= out.length;
    }
    out[j] += tone(i / rate);
  }
}

void writeWav(String path, Float64List samples, double peak) {
  var max_ = 0.0;
  for (final s in samples) {
    max_ = max(max_, s.abs());
  }
  final gain = max_ == 0 ? 0 : peak / max_;
  final data = ByteData(44 + samples.length * 2);
  void tag(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + i * 2, (samples[i] * gain * 32767).round().clamp(-32768, 32767),
        Endian.little);
  }
  File(path).writeAsBytesSync(data.buffer.asUint8List());
}

// ---------- ефекти ----------

Float64List whoosh() {
  const d = 0.5;
  final out = buffer(d);
  var low = 0.0;
  add(out, 0, d, (t) {
    final x = t / d;
    final k = 0.02 + 0.35 * sin(pi * x); // фільтр відкривається й закривається
    low += k * (noise() - low);
    return low * pow(sin(pi * x), 2);
  });
  return out;
}

Float64List pop() {
  final out = buffer(0.14);
  var phase = 0.0;
  add(out, 0, 0.14, (t) {
    phase += (300 + 900 * exp(-t * 40)) / rate;
    return sine(phase) * exp(-t * 35) * min(1, t * 800);
  });
  return out;
}

Float64List click() {
  final out = buffer(0.06);
  add(out, 0, 0.06, (t) => (noise() * 0.4 + sine(2200 * t)) * exp(-t * 130));
  return out;
}

Float64List ding() {
  final out = buffer(1.1);
  add(
    out,
    0,
    1.1,
    (t) =>
        (sine(1318.5 * t) + 0.5 * sine(2637 * t) * exp(-t * 3) + 0.25 * sine(3951 * t) * exp(-t * 6)) *
        exp(-t * 4) *
        min(1, t * 500),
  );
  return out;
}

Float64List boom() {
  final out = buffer(0.9);
  var phase = 0.0;
  var low = 0.0;
  add(out, 0, 0.9, (t) {
    phase += (40 + 80 * exp(-t * 12)) / rate;
    low += 0.08 * (noise() - low);
    return (sine(phase) + low * 1.5 * exp(-t * 18)) * exp(-t * 4.5) * min(1, t * 300);
  });
  return out;
}

Float64List riser() {
  const d = 1.4;
  final out = buffer(d);
  var phase = 0.0;
  var low = 0.0;
  add(out, 0, d, (t) {
    final x = t / d;
    phase += (200 + 1400 * x * x) / rate;
    low += (0.02 + 0.3 * x) * (noise() - low);
    return (sine(phase) * 0.35 + low) * x * x * min(1, (d - t) * 60);
  });
  return out;
}

// ---------- музика ----------

double freq(int midi) => 440 * pow(2, (midi - 69) / 12).toDouble();

void kick(Float64List out, double at, double level) {
  var phase = 0.0;
  add(out, at, 0.28, (t) {
    phase += (45 + 90 * exp(-t * 30)) / rate;
    return sine(phase) * exp(-t * 11) * level;
  }, wrap: true);
}

void hat(Float64List out, double at, double level) {
  var previous = 0.0;
  add(out, at, 0.07, (t) {
    final n = noise();
    final high = n - previous;
    previous = n;
    return high * exp(-t * 70) * level;
  }, wrap: true);
}

void snare(Float64List out, double at, double level) => add(
      out,
      at,
      0.2,
      (t) => (noise() * 0.8 + sine(190 * t) * 0.5) * exp(-t * 22) * level,
      wrap: true,
    );

void pad(Float64List out, double at, double length, List<int> notes, double level) => add(
      out,
      at,
      length + 0.4,
      (t) {
        final env = min(1.0, t / 0.4) * min(1.0, (length + 0.4 - t) / 0.4);
        var v = 0.0;
        for (final n in notes) {
          v += sine(freq(n) * t) + 0.5 * sine(freq(n) * 1.003 * t) + 0.15 * sine(freq(n) * 2 * t);
        }
        return v * env * level / notes.length;
      },
      wrap: true,
    );

void pluck(Float64List out, double at, int note, double level, {double decay = 7}) => add(
      out,
      at,
      0.6,
      (t) =>
          (sine(freq(note) * t) + 0.3 * sine(freq(note) * 2 * t)) *
          exp(-t * decay) *
          min(1, t * 400) *
          level,
      wrap: true,
    );

/// 8 тактів по 4 долі; акорди йдуть по два такти.
Float64List music(int bpm, List<List<int>> chords, void Function(Float64List out, double beat,
    int bar, List<int> chord, double barStart) bar) {
  final beat = 60 / bpm;
  final out = buffer(beat * 4 * 8);
  for (var b = 0; b < 8; b++) {
    bar(out, beat, b, chords[(b ~/ 2) % chords.length], b * 4 * beat);
  }
  return out;
}

Float64List calmLoop() => music(
      72,
      const [
        [57, 60, 64],
        [53, 57, 60],
        [48, 52, 55],
        [55, 59, 62],
      ],
      (out, beat, b, chord, start) {
        if (b.isEven) pad(out, start, beat * 8, chord, 0.5);
        for (var i = 0; i < 4; i++) {
          pluck(out, start + i * beat, chord[(i + b) % 3] + 12, 0.16, decay: 3.5);
        }
      },
    );

Float64List mediumLoop() => music(
      96,
      const [
        [60, 64, 67],
        [55, 59, 62],
        [57, 60, 64],
        [53, 57, 60],
      ],
      (out, beat, b, chord, start) {
        if (b.isEven) pad(out, start, beat * 8, chord, 0.28);
        for (var i = 0; i < 4; i++) {
          if (i.isEven) kick(out, start + i * beat, 0.7);
          if (i.isOdd) snare(out, start + i * beat, 0.18);
          hat(out, start + (i + 0.5) * beat, 0.12);
        }
        for (var i = 0; i < 8; i++) {
          pluck(out, start + i * beat / 2, chord[const [0, 2, 1, 2][i % 4]] + 12, 0.17);
        }
        pluck(out, start, chord[0] - 12, 0.4, decay: 3);
      },
    );

Float64List dynamicLoop() => music(
      124,
      const [
        [57, 60, 64],
        [57, 60, 64],
        [53, 57, 60],
        [55, 59, 62],
      ],
      (out, beat, b, chord, start) {
        for (var i = 0; i < 4; i++) {
          kick(out, start + i * beat, 0.9);
          if (i.isOdd) snare(out, start + i * beat, 0.3);
          hat(out, start + (i + 0.5) * beat, 0.22);
          hat(out, start + (i + 0.75) * beat, 0.1);
          pluck(out, start + (i + 0.5) * beat, chord[0] - 12, 0.45, decay: 9);
        }
        for (var i = 0; i < 16; i += 3) {
          pluck(out, start + i * beat / 4, chord[i % 3] + 12, 0.16, decay: 12);
        }
      },
    );

Future<void> main(List<String> args) async {
  if (args.length != 1 || !File(args[0]).existsSync()) {
    print('Використання: dart run scripts/make_sounds.dart <шлях до ffmpeg.exe>');
    exit(64);
  }
  Directory('assets/sfx').createSync(recursive: true);
  Directory('assets/music').createSync(recursive: true);
  final sfx = {
    'whoosh': whoosh(),
    'pop': pop(),
    'click': click(),
    'ding': ding(),
    'boom': boom(),
    'riser': riser(),
  };
  for (final e in sfx.entries) {
    writeWav('assets/sfx/${e.key}.wav', e.value, 0.8);
    print('sfx/${e.key}.wav ${(e.value.length / rate).toStringAsFixed(2)} с');
  }
  final loops = {'calm': calmLoop(), 'medium': mediumLoop(), 'dynamic': dynamicLoop()};
  for (final e in loops.entries) {
    final wav = '${Directory.systemTemp.path}/zalet_${e.key}.wav';
    writeWav(wav, e.value, 0.8);
    final target = 'assets/music/${e.key}.m4a';
    final result = await Process.run(
        args[0], ['-y', '-loglevel', 'error', '-i', wav, '-c:a', 'aac', '-b:a', '128k', target]);
    File(wav).deleteSync();
    if (result.exitCode != 0) {
      print(result.stderr);
      exit(1);
    }
    print('music/${e.key}.m4a ${(e.value.length / rate).toStringAsFixed(2)} с');
  }
}
