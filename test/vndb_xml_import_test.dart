import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vnora/core/api/endpoints/list_endpoint.dart';
import 'package:vnora/core/api/vndb_client.dart';
import 'package:vnora/core/models/vndb_export_data.dart';
import 'package:vnora/core/services/local_list_service.dart';
import 'package:vnora/core/services/vndb_import_service.dart';
import 'package:vnora/core/services/vndb_web_length_service.dart';
import 'package:vnora/core/services/vndb_xml_service.dart';

class _FakeVndbClient extends VndbClient {
  _FakeVndbClient({
    required this.onGet,
    required this.onPost,
    required this.onPatch,
  });

  final Future<Map<String, dynamic>> Function(String path) onGet;
  final Future<Map<String, dynamic>> Function(
    String path,
    Map<String, dynamic> body,
  ) onPost;
  final Future<void> Function(String path, Map<String, dynamic> body) onPatch;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    dynamic cancelToken,
  }) =>
      onGet(path);

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) =>
      onPost(path, body);

  @override
  Future<void> patch(
    String path, {
    Map<String, dynamic> body = const {},
    dynamic cancelToken,
  }) =>
      onPatch(path, body);
}

class _FakeWebLengthService extends VndbWebLengthService {
  _FakeWebLengthService({
    required this.onFetchForm,
    required this.onSubmitVotes,
  });

  final Future<LengthVoteFormData> Function(String vnId) onFetchForm;
  final Future<void> Function(String vnId, List<LengthVoteEntry> votes)
      onSubmitVotes;

  @override
  Future<LengthVoteFormData> fetchForm(
    String vnId, {
    CancelToken? cancelToken,
  }) =>
      onFetchForm(vnId);

  @override
  Future<void> submitVotes(
    String vnId,
    List<LengthVoteEntry> votes, {
    CancelToken? cancelToken,
  }) =>
      onSubmitVotes(vnId, votes);
}

void main() {
  group('vndb_xml_service', () {
    const sampleXml = '''<?xml version="1.0" encoding="UTF-8"?>
<vndb-export version="1.0" date="2026-12-21T13:12:12Z">
<user><name>tester</name><url>https://vndb.org/u42</url></user>
<labels>
  <label id="1" label="Playing" private="false" />
  <label id="2" label="Finished" private="false" />
  <label id="7" label="Voted" private="false" />
  <label id="10" label="Favorites" private="true" />
</labels>
<vns>
  <vn id="v23740" private="false">
    <title original="9-nine-はるいろ">9-nine- Haruiro</title>
    <label id="2" label="Finished" />
    <label id="7" label="Voted" />
    <label id="10" label="Favorites" />
    <added>2024-05-30T06:05:54Z</added>
    <modified>2024-05-31T08:05:27Z</modified>
    <vote timestamp="2024-05-31T07:05:38Z">8.5</vote>
    <started>2024-01-12</started>
    <finished>2024-01-15</finished>
    <notes>Line 1 &amp; Line 2</notes>
    <release id="r58538">
      <title original="DL版">Download &quot;Edition&quot;</title>
      <release-date>2019-04-26</release-date>
      <status>Obtained</status>
      <added>2025-01-26T02:01:43Z</added>
    </release>
  </vn>
  <vn id="v999" private="true">
    <title>Secret VN</title>
    <label id="1" label="Playing" />
  </vn>
</vns>
<length-votes>
  <vn id="v23740" private="false">
    <title original="9-nine-はるいろ">9-nine- Haruiro</title>
    <date>2025-01-20T02:01:36Z</date>
    <minutes>630</minutes>
    <speed>normal</speed>
    <notes>all routes &lt;100%&gt;</notes>
    <release id="r58538">
      <title>Download Edition</title>
      <release-date>2019-04-26</release-date>
    </release>
  </vn>
</length-votes>
<reviews>
  <review id="w1">Great!</review>
</reviews>
</vndb-export>''';

    test('parses standard VNDB export XML accurately', () {
      final doc = parseVndbExportXml(sampleXml);
      expect(doc.version, '1.0');
      expect(doc.hasUserData, isTrue);
      expect(doc.userName, 'tester');
      expect(doc.userUrl, 'https://vndb.org/u42');
      expect(doc.labels, hasLength(4));
      expect(doc.customLabels.single.id, 10);
      expect(doc.vns, hasLength(2));
      expect(doc.privateVnCount, 1);

      final first = doc.vns.first;
      expect(first.id, 'v23740');
      expect(first.vote, 85);
      expect(first.started, '2024-01-12');
      expect(first.finished, '2024-01-15');
      expect(first.notes, 'Line 1 & Line 2');
      expect(first.writableLabelIds, [2, 10]);
      expect(first.releases.single.id, 'r58538');
      expect(first.releases.single.statusCode, 2);

      expect(doc.lengthVotes, hasLength(1));
      final lv = doc.lengthVotes.single;
      expect(lv.vnId, 'v23740');
      expect(lv.minutes, 630);
      expect(lv.speed, 1);
      expect(lv.notes, 'all routes <100%>');
      expect(lv.formattedDuration, '10 小时 30 分钟');
      expect(doc.reviewsRawXml, hasLength(1));
    });

    test('exports sanitized XML omitting user, private, notes, and reviews', () {
      final doc = parseVndbExportXml(sampleXml);
      final sanitized = buildVndbExportXml(
        doc,
        includeUser: false,
        includePrivate: false,
        includeNotes: false,
        includeLengthVotes: true,
        includeReviews: false,
      );
      expect(sanitized, isNot(contains('<user>')));
      expect(sanitized, isNot(contains('tester')));
      expect(sanitized, isNot(contains('Secret VN')));
      expect(sanitized, isNot(contains('Line 1')));
      expect(sanitized, isNot(contains('Great!')));
      expect(sanitized, contains('<vote timestamp="2024-05-31T07:05:38Z">8.5</vote>'));
      expect(sanitized, contains('<minutes>630</minutes>'));

      final reparsed = parseVndbExportXml(sanitized);
      expect(reparsed.hasUserData, isFalse);
      expect(reparsed.vns, hasLength(1));
      expect(reparsed.vns.single.vote, 85);
      expect(reparsed.vns.single.notes, isNull);
      expect(reparsed.lengthVotes, hasLength(1));
      expect(reparsed.reviewsRawXml, isEmpty);
    });

    test('throws FormatException on non-VNDB XML', () {
      expect(
        () => parseVndbExportXml('<other-root />'),
        throwsFormatException,
      );
      expect(
        () => parseVndbExportXml('not xml'),
        throwsFormatException,
      );
    });

    test('parses local real VNDB export file if present', () async {
      final f = File(
        r'F:\下载备份\vndb-list-export-hdz45945-20261221131212.xml',
      );
      if (!await f.exists()) return;
      final content = await f.readAsString();
      final doc = parseVndbExportXml(content);
      expect(doc.hasUserData, isTrue);
      expect(doc.vns.length, 111);
      expect(doc.votedCount, 64);
      expect(doc.startedCount, 61);
      expect(doc.finishedCount, 59);
      expect(doc.releaseCount, 65);
      expect(doc.lengthVotes.length, 26);
    });
  });

  group('LocalListNotifier', () {
    late Directory tempDir;
    late File storeFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('vnora_local_list_');
      storeFile = File('${tempDir.path}/guest_ulist.json');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('supports guest CRUD, local play time, persistence, and XML export',
        () async {
      final notifier = LocalListNotifier(
        fileResolver: () async => storeFile,
        autoLoad: false,
      );
      await notifier.ensureLoaded();

      await notifier.upsertEntry(
        'v17',
        labelsSet: [2],
        vote: 90,
        started: '2026-10-01',
        finished: '2026-10-05',
        notes: 'Masterpiece',
      );
      await notifier.addLengthVote(
        const VndbExportLengthVote(
          vnId: 'v17',
          title: 'Ever17',
          minutes: 1500,
          speed: 1,
          notes: 'all endings',
        ),
      );

      expect(notifier.state.totalCount, 1);
      expect(notifier.state.lengthVoteCount, 1);
      final labels = notifier.state.labelDefsWithCounts;
      expect(labels.firstWhere((l) => l.id == 2).count, 1);
      expect(labels.firstWhere((l) => l.id == 7).count, 1);

      // Reload from disk in a fresh notifier instance.
      final reloaded = LocalListNotifier(
        fileResolver: () async => storeFile,
        autoLoad: false,
      );
      await reloaded.ensureLoaded();
      expect(reloaded.state.totalCount, 1);
      expect(reloaded.state.getUlistEntry('v17')?.vote, 90);
      expect(reloaded.state.lengthVotesFor('v17').single.minutes, 1500);

      final xml = buildVndbExportXml(
        reloaded.toExportDocument(),
        includeUser: false,
      );
      expect(xml, isNot(contains('<user>')));
      expect(xml, contains('v17'));
      expect(xml, contains('<vote'));
      expect(xml, contains('<minutes>1500</minutes>'));

      await reloaded.removeEntry('v17');
      expect(reloaded.state.totalCount, 0);
      expect(reloaded.state.lengthVoteCount, 0);
    });
  });

  group('VndbImportService', () {
    test('filters label 7 & missing custom labels, syncs releases and length votes',
        () async {
      final patchedCalls = <String, Map<String, dynamic>>{};
      final client = _FakeVndbClient(
        onGet: (path) async => {
          'labels': [
            {'id': 1, 'label': 'Playing', 'private': false, 'count': 0},
            {'id': 2, 'label': 'Finished', 'private': false, 'count': 0},
            {'id': 7, 'label': 'Voted', 'private': false, 'count': 0},
          ],
        },
        onPost: (path, body) async => {'results': [], 'more': false},
        onPatch: (path, body) async {
          patchedCalls[path] = body;
        },
      );

      final submittedLengthVotes = <String, List<LengthVoteEntry>>{};
      final webLength = _FakeWebLengthService(
        onFetchForm: (vnId) async => const LengthVoteFormData(
          vid: 'v23740',
          title: '9-nine-',
          maycount: true,
          votes: [
            LengthVoteEntry(
              id: 50,
              rid: ['r999'],
              lang: ['ja'],
              length: 120,
              speed: 1,
            ),
          ],
          releases: [
            LengthVoteRelease(
              id: 'r58538',
              title: 'DL Edition',
              lang: ['ja'],
            ),
          ],
        ),
        onSubmitVotes: (vnId, votes) async {
          submittedLengthVotes[vnId] = votes;
        },
      );

      final doc = VndbExportDocument(
        labels: [
          VndbExportLabel(id: 2, label: 'Finished'),
          VndbExportLabel(id: 7, label: 'Voted'),
          VndbExportLabel(id: 99, label: 'CustomMissing'),
        ],
        vns: [
          VndbExportVn(
            id: 'v23740',
            title: '9-nine-',
            labels: [
              VndbExportLabel(id: 2, label: 'Finished'),
              VndbExportLabel(id: 7, label: 'Voted'),
              VndbExportLabel(id: 99, label: 'CustomMissing'),
            ],
            vote: 85,
            started: '2024-01-12',
            finished: '2024-01-15',
            releases: [
              VndbExportRelease(id: 'r58538', status: 'Obtained'),
            ],
          ),
        ],
        lengthVotes: [
          VndbExportLengthVote(
            vnId: 'v23740',
            title: '9-nine-',
            minutes: 630,
            speed: 1,
            notes: 'test',
            releases: [VndbExportRelease(id: 'r58538')],
          ),
        ],
      );

      final service = VndbImportService(
        listEndpoint: ListEndpoint(client),
        webLengthService: webLength,
      );

      final result = await service.importToAccount(
        userId: 'u1',
        doc: doc,
        options: const VndbImportOptions(
          syncReleases: true,
          syncLengthVotes: true,
          vnDelay: Duration.zero,
          lengthDelay: Duration.zero,
        ),
        onProgress: (_) {},
        isCancelled: () => false,
      );

      expect(result.vnSucceeded, 1);
      expect(result.releaseSucceeded, 1);
      expect(result.lengthSucceeded, 1);
      expect(result.warnings, anyElement(contains('CustomMissing')));

      expect(patchedCalls['/ulist/v23740'], {
        'vote': 85,
        'started': '2024-01-12',
        'finished': '2024-01-15',
        'labels_set': [2],
      });
      expect(patchedCalls['/rlist/r58538'], {'status': 2});

      final submitted = submittedLengthVotes['v23740']!;
      expect(submitted, hasLength(2)); // Existing entry preserved + new added.
      expect(submitted.first.id, 50);
      expect(submitted.last.id, -1);
      expect(submitted.last.length, 630);
      expect(submitted.last.speed, 1);
      expect(submitted.last.lang, ['ja']);
      expect(submitted.last.notes, 'test');
    });
  });
}
