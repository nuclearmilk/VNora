import 'dart:isolate';

import 'package:xml/xml.dart';

import '../models/vndb_export_data.dart';

/// Formats a scaled integer vote (`10..100`) as VNDB XML string (`7`, `8.5`).
String formatVoteForXml(int vote) {
  if (vote % 10 == 0) return '${vote ~/ 10}';
  return (vote / 10.0).toStringAsFixed(1);
}

/// Parses a VNDB XML vote string (`7`, `8.5`, `10`) into scaled integer `10..100`.
int? parseVoteFromXml(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final val = double.tryParse(trimmed);
  if (val == null) return null;
  final scaled = (val * 10).round();
  if (scaled < 10 || scaled > 100) return null;
  return scaled;
}

bool _parseBoolAttr(String? value) {
  if (value == null) return false;
  final v = value.trim().toLowerCase();
  return v == 'true' || v == '1' || v == 'yes';
}

String? _nonEmptyText(XmlElement parent, String tag) {
  final el = parent.getElement(tag);
  if (el == null) return null;
  final text = el.innerText.trim();
  return text.isEmpty ? null : text;
}

VndbExportRelease _parseReleaseElement(XmlElement el) {
  final titleEl = el.getElement('title');
  return VndbExportRelease(
    id: (el.getAttribute('id') ?? '').trim(),
    title: titleEl?.innerText.trim() ?? '',
    originalTitle: titleEl?.getAttribute('original')?.trim(),
    releaseDate: _nonEmptyText(el, 'release-date'),
    status: _nonEmptyText(el, 'status'),
    added: _nonEmptyText(el, 'added'),
  );
}

/// Parses a VNDB standard XML list export (`<vndb-export version="1.0">`).
///
/// The `<user>`, `<labels>`, `<length-votes>`, and `<reviews>` elements are all
/// treated as optional so sanitized guest exports round-trip cleanly.
VndbExportDocument parseVndbExportXml(String xmlContent) {
  if (xmlContent.trim().isEmpty) {
    throw const FormatException('XML 文件内容为空');
  }

  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xmlContent);
  } on XmlException catch (e) {
    throw FormatException('XML 格式解析失败：${e.message}');
  }

  final root = doc.rootElement;
  if (root.name.local != 'vndb-export') {
    throw FormatException(
      '不是有效的 VNDB 导出文件（根节点应为 <vndb-export>，实际为 <${root.name.local}>）',
    );
  }

  final version = root.getAttribute('version')?.trim() ?? '1.0';
  final date = root.getAttribute('date')?.trim();

  // Optional <user> section.
  final userEl = root.getElement('user');
  final userName = userEl == null ? null : _nonEmptyText(userEl, 'name');
  final userUrl = userEl == null ? null : _nonEmptyText(userEl, 'url');

  // <labels> section.
  final labels = <VndbExportLabel>[];
  final labelNameById = <int, String>{};
  final labelsEl = root.getElement('labels');
  if (labelsEl != null) {
    for (final l in labelsEl.findElements('label')) {
      final id = int.tryParse(l.getAttribute('id')?.trim() ?? '');
      final name = l.getAttribute('label')?.trim() ?? '';
      if (id == null || name.isEmpty) continue;
      final isPrivate = _parseBoolAttr(l.getAttribute('private'));
      labels.add(VndbExportLabel(id: id, label: name, private: isPrivate));
      labelNameById[id] = name;
    }
  }

  // <vns> section (single-pass childElement traversal per <vn>).
  final vns = <VndbExportVn>[];
  final vnsEl = root.getElement('vns');
  if (vnsEl != null) {
    for (final vnEl in vnsEl.findElements('vn')) {
      final id = (vnEl.getAttribute('id') ?? '').trim();
      if (id.isEmpty) continue;

      final isPrivate = _parseBoolAttr(vnEl.getAttribute('private'));
      var title = '';
      String? originalTitle;
      final vnLabels = <VndbExportLabel>[];
      int? vote;
      String? voteTimestamp;
      final releases = <VndbExportRelease>[];
      String? notes;
      String? added;
      String? modified;
      String? started;
      String? finished;

      for (final child in vnEl.childElements) {
        switch (child.name.local) {
          case 'title':
            title = child.innerText.trim();
            originalTitle = child.getAttribute('original')?.trim();
          case 'label':
            final lid = int.tryParse(child.getAttribute('id')?.trim() ?? '');
            if (lid != null) {
              final lname = child.getAttribute('label')?.trim() ??
                  labelNameById[lid] ??
                  'Label $lid';
              vnLabels.add(VndbExportLabel(id: lid, label: lname));
            }
          case 'vote':
            vote = parseVoteFromXml(child.innerText);
            voteTimestamp = child.getAttribute('timestamp')?.trim();
          case 'release':
            final rel = _parseReleaseElement(child);
            if (rel.id.isNotEmpty) releases.add(rel);
          case 'notes':
            final rawNotes = child.innerText;
            if (rawNotes.trim().isNotEmpty) notes = rawNotes;
          case 'added':
            final t = child.innerText.trim();
            if (t.isNotEmpty) added = t;
          case 'modified':
            final t = child.innerText.trim();
            if (t.isNotEmpty) modified = t;
          case 'started':
            final t = child.innerText.trim();
            if (t.isNotEmpty) started = t;
          case 'finished':
            final t = child.innerText.trim();
            if (t.isNotEmpty) finished = t;
        }
      }

      vns.add(
        VndbExportVn(
          id: id,
          private: isPrivate,
          title: title,
          originalTitle: originalTitle,
          labels: vnLabels,
          added: added,
          modified: modified,
          vote: vote,
          voteTimestamp: voteTimestamp,
          started: started,
          finished: finished,
          notes: notes,
          releases: releases,
        ),
      );
    }
  }

  // <length-votes> section (single-pass childElement traversal per <vn>).
  final lengthVotes = <VndbExportLengthVote>[];
  final lvEl = root.getElement('length-votes');
  if (lvEl != null) {
    for (final vnEl in lvEl.findElements('vn')) {
      final vnId = (vnEl.getAttribute('id') ?? '').trim();
      if (vnId.isEmpty) continue;

      final isPrivate = _parseBoolAttr(vnEl.getAttribute('private'));
      var title = '';
      String? originalTitle;
      int? minutes;
      String? speedRaw;
      String? notes;
      String? dateStr;
      final releases = <VndbExportRelease>[];

      for (final child in vnEl.childElements) {
        switch (child.name.local) {
          case 'minutes':
            minutes = int.tryParse(child.innerText.trim());
          case 'title':
            title = child.innerText.trim();
            originalTitle = child.getAttribute('original')?.trim();
          case 'date':
            final t = child.innerText.trim();
            if (t.isNotEmpty) dateStr = t;
          case 'speed':
            final t = child.innerText.trim();
            if (t.isNotEmpty) speedRaw = t;
          case 'notes':
            final rawNotes = child.innerText;
            if (rawNotes.trim().isNotEmpty) notes = rawNotes;
          case 'release':
            final rel = _parseReleaseElement(child);
            if (rel.id.isNotEmpty) releases.add(rel);
        }
      }

      if (minutes == null || minutes <= 0) continue;
      final speed = VndbLengthSpeed.toCode(speedRaw);

      lengthVotes.add(
        VndbExportLengthVote(
          vnId: vnId,
          private: isPrivate,
          title: title,
          originalTitle: originalTitle,
          date: dateStr,
          minutes: minutes,
          speed: speed,
          notes: notes,
          releases: releases,
        ),
      );
    }
  }

  // <reviews> section — preserve raw XML nodes if present.
  final reviewsRawXml = <String>[];
  final reviewsEl = root.getElement('reviews');
  if (reviewsEl != null) {
    for (final child in reviewsEl.children) {
      if (child is XmlElement) {
        reviewsRawXml.add(child.toXmlString());
      }
    }
  }

  return VndbExportDocument(
    version: version,
    date: date,
    userName: userName,
    userUrl: userUrl,
    labels: labels,
    vns: vns,
    lengthVotes: lengthVotes,
    reviewsRawXml: reviewsRawXml,
  );
}

/// Serializes a [VndbExportDocument] to VNDB-compatible XML (`vndb-export` v1.0).
String buildVndbExportXml(
  VndbExportDocument doc, {
  bool includeUser = false,
  bool includePrivate = true,
  bool includeNotes = true,
  bool includeLengthVotes = true,
  bool includeReviews = true,
}) {
  final exportDate = _formatUtcIso(DateTime.now().toUtc());
  final builder = XmlBuilder();
  builder.processing('xml', 'version="1.0" encoding="UTF-8"');

  builder.element(
    'vndb-export',
    attributes: {
      'version': doc.version.isNotEmpty ? doc.version : '1.0',
      'date': doc.date?.isNotEmpty == true ? doc.date! : exportDate,
    },
    nest: () {
      // Optional <user> section (omitted for guest/sanitized exports).
      if (includeUser && doc.hasUserData) {
        builder.element('user', nest: () {
          if (doc.userName != null && doc.userName!.trim().isNotEmpty) {
            builder.element('name', nest: doc.userName!.trim());
          }
          if (doc.userUrl != null && doc.userUrl!.trim().isNotEmpty) {
            builder.element('url', nest: doc.userUrl!.trim());
          }
        });
      }

      // Build labels list (ensure system labels + referenced labels are included).
      final labelMap = <int, VndbExportLabel>{
        for (final l in kDefaultVndbLabels) l.id: l,
      };
      for (final l in doc.labels) {
        if (!includePrivate && l.private) continue;
        labelMap[l.id] = l;
      }
      final sortedLabels = labelMap.values.toList()
        ..sort((a, b) => a.id.compareTo(b.id));

      builder.element('labels', nest: () {
        for (final l in sortedLabels) {
          builder.element(
            'label',
            attributes: {
              'id': '${l.id}',
              'label': l.label,
              'private': l.private ? 'true' : 'false',
            },
          );
        }
      });

      // <vns> section.
      builder.element('vns', nest: () {
        final vnsToWrite = includePrivate
            ? doc.vns
            : doc.vns.where((v) => !v.private).toList();

        for (final vn in vnsToWrite) {
          builder.element(
            'vn',
            attributes: {
              'id': vn.id,
              'private': vn.private ? 'true' : 'false',
            },
            nest: () {
              final titleAttrs = <String, String>{};
              if (vn.originalTitle != null &&
                  vn.originalTitle!.trim().isNotEmpty) {
                titleAttrs['original'] = vn.originalTitle!.trim();
              }
              builder.element(
                'title',
                attributes: titleAttrs,
                nest: vn.title.isNotEmpty ? vn.title : vn.id,
              );

              final emittedLabelIds = <int>{};
              for (final l in vn.labels) {
                if (l.id == 0 || !emittedLabelIds.add(l.id)) continue;
                final resolvedName = labelMap[l.id]?.label ?? l.label;
                builder.element(
                  'label',
                  attributes: {
                    'id': '${l.id}',
                    'label': resolvedName,
                  },
                );
              }
              if (vn.vote != null && emittedLabelIds.add(7)) {
                builder.element(
                  'label',
                  attributes: {
                    'id': '7',
                    'label': labelMap[7]?.label ?? 'Voted',
                  },
                );
              }

              if (vn.added != null && vn.added!.trim().isNotEmpty) {
                builder.element('added', nest: vn.added!.trim());
              }
              if (vn.modified != null && vn.modified!.trim().isNotEmpty) {
                builder.element('modified', nest: vn.modified!.trim());
              }
              if (vn.vote != null) {
                final voteAttrs = <String, String>{};
                if (vn.voteTimestamp != null &&
                    vn.voteTimestamp!.trim().isNotEmpty) {
                  voteAttrs['timestamp'] = vn.voteTimestamp!.trim();
                }
                builder.element(
                  'vote',
                  attributes: voteAttrs,
                  nest: formatVoteForXml(vn.vote!),
                );
              }
              if (vn.started != null && vn.started!.trim().isNotEmpty) {
                builder.element('started', nest: vn.started!.trim());
              }
              if (vn.finished != null && vn.finished!.trim().isNotEmpty) {
                builder.element('finished', nest: vn.finished!.trim());
              }
              if (includeNotes &&
                  vn.notes != null &&
                  vn.notes!.trim().isNotEmpty) {
                builder.element('notes', nest: vn.notes!);
              }

              for (final rel in vn.releases) {
                _writeReleaseElement(builder, rel, includeStatus: true);
              }
            },
          );
        }
      });

      // <length-votes> section.
      builder.element('length-votes', nest: () {
        if (!includeLengthVotes) return;
        final votesToWrite = includePrivate
            ? doc.lengthVotes
            : doc.lengthVotes.where((v) => !v.private).toList();
        for (final lv in votesToWrite) {
          builder.element(
            'vn',
            attributes: {
              'id': lv.vnId,
              'private': lv.private ? 'true' : 'false',
            },
            nest: () {
              final titleAttrs = <String, String>{};
              if (lv.originalTitle != null &&
                  lv.originalTitle!.trim().isNotEmpty) {
                titleAttrs['original'] = lv.originalTitle!.trim();
              }
              builder.element(
                'title',
                attributes: titleAttrs,
                nest: lv.title.isNotEmpty ? lv.title : lv.vnId,
              );
              if (lv.date != null && lv.date!.trim().isNotEmpty) {
                builder.element('date', nest: lv.date!.trim());
              }
              builder.element('minutes', nest: '${lv.minutes}');
              final speedStr = VndbLengthSpeed.toXmlString(lv.speed);
              if (speedStr != null) {
                builder.element('speed', nest: speedStr);
              }
              if (includeNotes &&
                  lv.notes != null &&
                  lv.notes!.trim().isNotEmpty) {
                builder.element('notes', nest: lv.notes!);
              }
              for (final rel in lv.releases) {
                _writeReleaseElement(builder, rel, includeStatus: false);
              }
            },
          );
        }
      });

      // <reviews> section.
      builder.element('reviews', nest: () {
        if (!includeReviews) return;
        for (final raw in doc.reviewsRawXml) {
          builder.xml(raw);
        }
      });
    },
  );

  return builder.buildDocument().toXmlString(pretty: true, indent: '  ');
}

void _writeReleaseElement(
  XmlBuilder builder,
  VndbExportRelease rel, {
  required bool includeStatus,
}) {
  builder.element(
    'release',
    attributes: {'id': rel.id},
    nest: () {
      final titleAttrs = <String, String>{};
      if (rel.originalTitle != null && rel.originalTitle!.trim().isNotEmpty) {
        titleAttrs['original'] = rel.originalTitle!.trim();
      }
      builder.element(
        'title',
        attributes: titleAttrs,
        nest: rel.title.isNotEmpty ? rel.title : rel.id,
      );
      if (rel.releaseDate != null && rel.releaseDate!.trim().isNotEmpty) {
        builder.element('release-date', nest: rel.releaseDate!.trim());
      }
      if (includeStatus && rel.status != null && rel.status!.trim().isNotEmpty) {
        builder.element('status', nest: rel.status!.trim());
      }
      if (rel.added != null && rel.added!.trim().isNotEmpty) {
        builder.element('added', nest: rel.added!.trim());
      }
    },
  );
}

String _formatUtcIso(DateTime dt) {
  final utc = dt.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final h = utc.hour.toString().padLeft(2, '0');
  final min = utc.minute.toString().padLeft(2, '0');
  final s = utc.second.toString().padLeft(2, '0');
  return '$y-$m-${d}T$h:$min:${s}Z';
}

/// Top-level Isolate wrapper for [parseVndbExportXml] so UI `State` instances
/// are never captured in the isolate closure context.
Future<VndbExportDocument> parseVndbExportXmlAsync(String xmlContent) {
  if (xmlContent.length <= 16384) {
    return Future<VndbExportDocument>.value(parseVndbExportXml(xmlContent));
  }
  return Isolate.run(() => parseVndbExportXml(xmlContent));
}

/// Top-level Isolate wrapper for [buildVndbExportXml] so UI `State` instances
/// are never captured in the isolate closure context.
Future<String> buildVndbExportXmlAsync(
  VndbExportDocument doc, {
  bool includeUser = false,
  bool includePrivate = true,
  bool includeNotes = true,
  bool includeLengthVotes = true,
  bool includeReviews = true,
}) {
  if (doc.vns.length <= 60 && doc.lengthVotes.length <= 40) {
    return Future<String>.value(
      buildVndbExportXml(
        doc,
        includeUser: includeUser,
        includePrivate: includePrivate,
        includeNotes: includeNotes,
        includeLengthVotes: includeLengthVotes,
        includeReviews: includeReviews,
      ),
    );
  }
  return Isolate.run(
    () => buildVndbExportXml(
      doc,
      includeUser: includeUser,
      includePrivate: includePrivate,
      includeNotes: includeNotes,
      includeLengthVotes: includeLengthVotes,
      includeReviews: includeReviews,
    ),
  );
}
