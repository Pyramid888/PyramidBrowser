import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/utils.dart';
import '../data/models.dart';
import '../data/strasse_vault.dart';
import '../data/repositories.dart';

class _Job {
  CancelToken? token;
  int startOffset = 0;
  int lastBytes = 0;
  DateTime lastTick = DateTime.now();
  double speed = 0;
  bool userStopped = false;
}

class DownloadsNotifier extends StateNotifier<List<DownloadItem>> {
  final DownloadRepository repo;
  final String profileId;
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    followRedirects: true,
    headers: {'User-Agent': 'Mozilla/5.0 (StrasseBrowser)'},
  ));
  final Map<int, _Job> _jobs = {};
  final Map<int, Future<void>> _running = {};
  bool _locking = false;
  final bool secureVault;

  DownloadsNotifier(this.repo, this.profileId, {this.secureVault = false}) : super(const []);

  String _purpose(int id, {bool partial = false}) =>
      'download-$profileId-$id${partial ? '-part' : ''}';

  Future<void> _sealUntrackedFiles(
    Directory directory,
    Iterable<DownloadItem> trackedItems,
  ) async {
    final tracked = <String>{};
    for (final item in trackedItems) {
      tracked.add(p.normalize(item.savePath));
      tracked.add(p.normalize(item.savePath + '.part'));
    }

    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final path = p.normalize(entity.path);
      final name = p.basename(path);

      if (name.endsWith('.restore.tmp')) {
        await StrasseVault.eraseTemporaryFile(entity);
        continue;
      }
      if (name.endsWith('.pvlt.tmp')) {
        // Fichier temporaire déjà chiffré ; il n'est pas restaurable.
        if (await entity.exists()) await entity.delete();
        continue;
      }
      if (name.endsWith('.pvlt')) continue;
      if (tracked.contains(path)) continue;

      final relativePath = p.relative(path, from: directory.path);
      final purpose = 'download-orphan-' + profileId + '-' + relativePath;
      await StrasseVault.sealFile(
        clearFile: entity,
        sealedFile: File(path + '.pvlt'),
        purpose: purpose,
      );
    }
  }

  Future<void> load() async {
    _locking = false;
    final items = await repo.all();
    final directory = await _saveDir();
    final restored = <DownloadItem>[];

    for (final original in items) {
      var item = original;
      final oldPath = File(item.savePath);
      final oldPart = File('${item.savePath}.part');
      final privatePath = _uniquePath(directory, item.fileName);
      final isPrivate = p.isWithin(directory.path, p.normalize(item.savePath));

      if (!isPrivate) {
        final destination = privatePath;
        if (await oldPath.exists()) {
          await oldPath.copy(destination);
          await oldPath.delete();
        }
        if (await oldPart.exists()) {
          await oldPart.copy('${destination}.part');
          await oldPart.delete();
        }
        item = item.copyWith(savePath: destination, fileName: p.basename(destination));
        await repo.save(item);
      }

      if (secureVault) {
        await StrasseVault.restoreFile(
          sealedFile: File('${item.savePath}.pvlt'),
          clearFile: File(item.savePath),
          purpose: _purpose(item.id),
        );
        await StrasseVault.restoreFile(
          sealedFile: File('${item.savePath}.part.pvlt'),
          clearFile: File('${item.savePath}.part'),
          purpose: _purpose(item.id, partial: true),
        );
      }

      restored.add(
        (item.status == DownloadStatus.running || item.status == DownloadStatus.queued)
            ? item.copyWith(status: DownloadStatus.paused)
            : item,
      );
    }
    if (secureVault) await _sealUntrackedFiles(directory, restored);
    state = restored;
  }

  Future<Directory> _saveDir() async {
    final support = await getApplicationSupportDirectory();
    final safeProfile = p.basename(profileId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_'));
    final directory = Directory(p.join(support.path, 'pyramid-downloads', safeProfile));
    await directory.create(recursive: true);
    if (secureVault) await StrasseVault.protectPath(directory.path);
    return directory;
  }

  String _uniquePath(Directory dir, String name) {
    var candidate = p.join(dir.path, name);
    if (!File(candidate).existsSync() && !File('$candidate.part').existsSync()) return candidate;
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    var i = 1;
    while (File(p.join(dir.path, '$base ($i)$ext')).existsSync()) {
      i++;
    }
    return p.join(dir.path, '$base ($i)$ext');
  }

  /// Enregistre des octets (PDF exporté, fichier reçu via Drop) dans le dossier de téléchargements.
  Future<String> saveBytes(String name, List<int> bytes) async {
    if (_locking) throw StateError('StrasseVault est en cours de verrouillage.');
    final dir = await _saveDir();
    final path = _uniquePath(dir, sanitizeFileName(name));
    await File(path).writeAsBytes(bytes, flush: true);
    if (secureVault) await StrasseVault.protectPath(path);
    final id = await repo.insert('pyramid-local://document', p.basename(path), path);
    final item = DownloadItem(
      id: id,
      url: 'pyramid-local://document',
      fileName: p.basename(path),
      savePath: path,
      totalBytes: bytes.length,
      receivedBytes: bytes.length,
      status: DownloadStatus.completed,
      createdAt: DateTime.now(),
    );
    await repo.save(item);
    state = [item, ...state];
    return path;
  }

  Future<int> enqueue(String url, {String? fileName, Map<String, String>? headers}) async {
    final dir = await _saveDir();
    final name = sanitizeFileName(fileName == null || fileName.isEmpty ? fileNameFromUrl(url) : fileName);
    final path = _uniquePath(dir, name);
    final id = await repo.insert(url, p.basename(path), path);
    final item = DownloadItem(
      id: id,
      url: url,
      fileName: p.basename(path),
      savePath: path,
      totalBytes: -1,
      receivedBytes: 0,
      status: DownloadStatus.queued,
      createdAt: DateTime.now(),
    );
    state = [item, ...state];
    _start(id, headers: headers);
    return id;
  }

  void _start(int id, {Map<String, String>? headers}) {
    if (_locking || _running.containsKey(id)) return;
    final task = _run(id, headers: headers);
    _running[id] = task;
    task.whenComplete(() {
      _running.remove(id);
    });
  }

  DownloadItem? _get(int id) {
    for (final d in state) {
      if (d.id == id) return d;
    }
    return null;
  }

  void _set(DownloadItem d) {
    state = [for (final x in state) x.id == d.id ? d : x];
  }

  Future<void> _run(int id, {Map<String, String>? headers}) async {
    final item = _get(id);
    if (item == null) return;
    final job = _jobs.putIfAbsent(id, _Job.new);
    job.userStopped = false;
    job.token = CancelToken();
    final part = File('${item.savePath}.part');
    var offset = await part.exists() ? await part.length() : 0;
    job.startOffset = offset;
    job.lastBytes = offset;
    job.lastTick = DateTime.now();
    _set(item.copyWith(status: DownloadStatus.running, receivedBytes: offset));
    try {
      final resp = await _dio.download(
        item.url,
        part.path,
        cancelToken: job.token,
        deleteOnError: false,
        fileAccessMode: offset > 0 ? FileAccessMode.append : FileAccessMode.write,
        options: Options(headers: {...?headers, if (offset > 0) 'Range': 'bytes=$offset-'}, validateStatus: (s) => s != null && s < 400),
        onReceiveProgress: (rec, total) {
          final cur = _get(id);
          if (cur == null) return;
          final received = job.startOffset + rec;
          final tot = total > 0 ? job.startOffset + total : cur.totalBytes;
          final now = DateTime.now();
          final dt = now.difference(job.lastTick).inMilliseconds;
          if (dt >= 400) {
            final inst = (received - job.lastBytes) * 1000 / dt;
            job.speed = job.speed == 0 ? inst : job.speed * 0.6 + inst * 0.4;
            job.lastBytes = received;
            job.lastTick = now;
          }
          Duration? eta;
          if (job.speed > 1 && tot > 0) eta = Duration(seconds: ((tot - received) / job.speed).round());
          _set(cur.copyWith(receivedBytes: received, totalBytes: tot, speed: job.speed, eta: eta, status: DownloadStatus.running));
        },
      );
      // Nom de fichier proposé par le serveur (Content-Disposition) si l'URL n'en donnait pas.
      var finalPath = item.savePath;
      final cd = resp.headers.value('content-disposition');
      if (cd != null && item.fileName.startsWith('telechargement_')) {
        final m = RegExp('filename\\*?=(?:UTF-8\'\')?"?([^";]+)"?', caseSensitive: false).firstMatch(cd);
        if (m != null) {
          final dir = Directory(p.dirname(item.savePath));
          finalPath = _uniquePath(dir, sanitizeFileName(Uri.decodeComponent(m.group(1)!)));
        }
      }
      await part.rename(finalPath);
      final size = await File(finalPath).length();
      final done = _get(id)!.copyWith(
        savePath: finalPath,
        fileName: p.basename(finalPath),
        receivedBytes: size,
        totalBytes: size,
        status: DownloadStatus.completed,
        speed: 0,
        eta: null,
      );
      _set(done);
      await repo.save(done);
    } on DioException catch (e) {
      final cur = _get(id);
      if (cur == null) return;
      if (CancelToken.isCancel(e)) {
        final status = job.userStopped ? cur.status : DownloadStatus.paused;
        final u = cur.copyWith(status: status, speed: 0, eta: null);
        _set(u);
        await repo.save(u);
      } else {
        final u = cur.copyWith(status: DownloadStatus.failed, speed: 0, eta: null, error: e.message ?? 'Erreur réseau');
        _set(u);
        await repo.save(u);
      }
    } catch (e) {
      final cur = _get(id);
      if (cur != null) {
        final u = cur.copyWith(status: DownloadStatus.failed, speed: 0, eta: null, error: e.toString());
        _set(u);
        await repo.save(u);
      }
    } finally {
      _jobs.remove(id);
    }
  }

  void pause(int id) {
    final j = _jobs[id];
    final cur = _get(id);
    if (j == null || cur == null) return;
    j.userStopped = true;
    j.token?.cancel('pause');
    _set(cur.copyWith(status: DownloadStatus.paused, speed: 0, eta: null));
  }

  Future<void> resume(int id) async {
    if (_locking) return;
    final cur = _get(id);
    if (cur == null) return;
    if (cur.status == DownloadStatus.paused || cur.status == DownloadStatus.failed || cur.status == DownloadStatus.canceled) {
      _start(id);
    }
  }

  Future<void> cancel(int id) async {
    final cur = _get(id);
    if (cur == null) return;
    final j = _jobs[id];
    j?.userStopped = true;
    j?.token?.cancel('cancel');
    final part = File('${cur.savePath}.part');
    if (await part.exists()) await part.delete();
    final u = cur.copyWith(status: DownloadStatus.canceled, receivedBytes: 0, speed: 0, eta: null);
    _set(u);
    await repo.save(u);
  }

  Future<void> remove(int id, {bool deleteFile = false}) async {
    final cur = _get(id);
    if (cur == null) return;
    _jobs[id]?.token?.cancel('remove');
    if (deleteFile) {
      for (final path in [cur.savePath, cur.savePath + '.part']) {
        for (final candidate in [path, path + '.pvlt']) {
          final file = File(candidate);
          if (await file.exists()) await file.delete();
        }
      }
    }
    await repo.delete(id);
    state = state.where((d) => d.id != id).toList();
  }

  Future<void> clearFinished() async {
    for (final d in state.where((d) => !d.isActive && d.status != DownloadStatus.paused).toList()) {
      await remove(d.id);
    }
  }

  Future<void> open(int id) async {
    final cur = _get(id);
    if (cur != null && cur.status == DownloadStatus.completed) {
      await OpenFilex.open(cur.savePath);
    }
  }

  Future<void> lockAndSeal() async {
    if (_locking) return;
    _locking = true;

    try {
      for (final job in _jobs.values) {
        job.userStopped = false;
        job.token?.cancel('StrasseVault lock');
      }

      final active = _running.values.toList();
      if (active.isNotEmpty) {
        await Future.wait(active.map((task) async {
          try {
            await task;
          } catch (_) {}
        }));
      }

      if (secureVault) {
        for (final item in state) {
          final mainFile = File(item.savePath);
          final partFile = File('${item.savePath}.part');
          if (await mainFile.exists()) {
            await StrasseVault.sealFile(
              clearFile: mainFile,
              sealedFile: File('${item.savePath}.pvlt'),
              purpose: _purpose(item.id),
            );
          }
          if (await partFile.exists()) {
            await StrasseVault.sealFile(
              clearFile: partFile,
              sealedFile: File('${item.savePath}.part.pvlt'),
              purpose: _purpose(item.id, partial: true),
            );
          }
        }

        final directory = await _saveDir();
        await _sealUntrackedFiles(directory, const <DownloadItem>[]);
      }
      state = [
        for (final item in state)
          if (item.status == DownloadStatus.running || item.status == DownloadStatus.queued)
            item.copyWith(status: DownloadStatus.paused, speed: 0, eta: null)
          else
            item
      ];
      for (final item in state) {
        await repo.save(item);
      }
    } catch (_) {
      _locking = false;
      rethrow;
    }
  }

  bool get hasActive => state.any((d) => d.isActive);
  double get globalProgress {
    final act = state.where((d) => d.isActive && d.totalBytes > 0).toList();
    if (act.isEmpty) return 0;
    return act.map((d) => d.progress).reduce((a, b) => a + b) / act.length;
  }
}
