import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/grouper.dart';

/// The three model tiers.  Entries live in assets/models/manifest.json.
enum ModelTier {
  mobile('Fast', 'MobileNetV4 · 5 MB · runs on any phone'),
  balanced('Balanced', 'DINOv2-S · 25 MB · better at re-framed shots'),
  accurate('Accurate', 'DINOv2-B · 350 MB download · desktop');

  const ModelTier(this.label, this.blurb);
  final String label;
  final String blurb;
}

class ModelSpec {
  ModelSpec(this.tier, Map<String, dynamic> j)
      : file = j['file'] as String,
        url = j['url'] as String?,
        size = j['size'] as int,
        dim = j['dim'] as int,
        output = (j['output'] as String?) ?? 'embedding',
        mean = (j['mean'] as List).cast<num>().map((e) => e.toDouble()).toList(),
        std = (j['std'] as List).cast<num>().map((e) => e.toDouble()).toList(),
        params = GroupingParams(weakSim: (j['weak'] as num).toDouble(), strongSim: (j['strong'] as num).toDouble());

  final ModelTier tier;
  final String file;

  /// Set for models that are downloaded on demand instead of bundled.
  final String? url;
  final int size, dim;

  /// `embedding` for our trimmed graphs; `last_hidden_state` for raw DINOv2
  /// exports, in which case the CLS token (row 0) is used.
  final String output;
  final List<double> mean, std;
  final GroupingParams params;

  bool get bundled => url == null;

  static Future<Map<ModelTier, ModelSpec>> loadAll() async {
    final j = jsonDecode(await rootBundle.loadString('assets/models/manifest.json')) as Map<String, dynamic>;
    return {
      for (final t in ModelTier.values)
        if (j[t.name] != null) t: ModelSpec(t, j[t.name] as Map<String, dynamic>),
    };
  }

  Future<File> downloadedFile() async => File(p.join((await getApplicationSupportDirectory()).path, 'models', file));

  Future<bool> isAvailable() async => bundled || await (await downloadedFile()).exists();

  /// Downloads a non-bundled model, reporting progress in [0, 1].
  Future<void> download(void Function(double) onProgress) async {
    final dest = await downloadedFile();
    await dest.parent.create(recursive: true);
    final tmp = File('${dest.path}.part');
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse(url!))).close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url!));
      final sink = tmp.openWrite();
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (res.contentLength > 0) onProgress(got / res.contentLength);
      }
      await sink.close();
      await tmp.rename(dest.path);
    } finally {
      client.close();
    }
  }
}

class Embedder {
  Embedder._(this.spec, this._session);

  final ModelSpec spec;
  final OrtSession _session;

  static Future<Embedder> load(ModelSpec spec) async {
    final ort = OnnxRuntime();
    final available = await ort.getAvailableProviders();
    // Hardware back-ends first; ORT falls back down the list.
    final wanted = [
      if (Platform.isAndroid) OrtProvider.XNNPACK,
      if (Platform.isIOS || Platform.isMacOS) OrtProvider.CORE_ML,
      if (Platform.isWindows) OrtProvider.DIRECT_ML,
      if (Platform.isLinux || Platform.isWindows) OrtProvider.CUDA,
      OrtProvider.CPU,
    ].where(available.contains).toList();
    final options = OrtSessionOptions(
      providers: wanted.isEmpty ? null : wanted,
      intraOpNumThreads: math.max(1, math.min(Platform.numberOfProcessors - 1, 8)),
    );
    final session = spec.bundled
        ? await ort.createSessionFromAsset('assets/models/${spec.file}', options: options)
        : await ort.createSession((await spec.downloadedFile()).path, options: options);
    return Embedder._(spec, session);
  }

  /// Number of images per inference call.
  int get batchSize => Platform.isAndroid || Platform.isIOS ? 4 : 8;

  /// Embeds a batch of prepared CHW tensors; returns L2-normalised vectors.
  Future<List<Float32List>> embed(List<Float32List> chws) async {
    final s = spec.size, b = chws.length;
    final input = Float32List(b * 3 * s * s);
    for (var i = 0; i < b; i++) {
      input.setAll(i * 3 * s * s, chws[i]);
    }
    final x = await OrtValue.fromList(input, [b, 3, s, s]);
    final outputs = await _session.run({'pixel_values': x});
    try {
      final flat = await outputs[spec.output]!.asFlattenedList();
      final rowLen = flat.length ~/ b; // dim, or tokens*dim for last_hidden_state
      return [
        for (var i = 0; i < b; i++) _normalised(flat, i * rowLen, spec.dim),
      ];
    } finally {
      await x.dispose();
      for (final v in outputs.values) {
        await v.dispose();
      }
    }
  }

  Future<void> close() => _session.close();
}

Float32List _normalised(List<dynamic> flat, int offset, int dim) {
  final v = Float32List(dim);
  var norm = 0.0;
  for (var k = 0; k < dim; k++) {
    final x = (flat[offset + k] as num).toDouble();
    v[k] = x;
    norm += x * x;
  }
  final inv = 1 / math.sqrt(norm + 1e-12);
  for (var k = 0; k < dim; k++) {
    v[k] *= inv;
  }
  return v;
}
