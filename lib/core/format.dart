String fmtHeat(dynamic raw) {
  if (raw == null) return '';
  final s = raw.toString().trim();
  if (s.isEmpty || s == '0') return '';
  if (s.contains('万') || s.contains('亿')) return s;
  final n = num.tryParse(s);
  if (n == null || n <= 0) return s;
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)}亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(n >= 100000 ? 0 : 1)}万';
  return n.toInt().toString();
}

String fmtDuration(Duration d) {
  final total = d.inSeconds.clamp(0, 359999);
  final m = total ~/ 60;
  final s = total % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String fmtBytes(num bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${bytes.toInt()} B';
}

String fmtSpeed(num bytesPerSec) {
  if (bytesPerSec <= 0) return '0 KB/s';
  if (bytesPerSec >= 1024 * 1024) return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
}

String pickId(Map<String, dynamic> m) {
  return (m['seriesId'] ?? m['id'] ?? m['bookId'] ?? m['book_id'] ?? '').toString();
}

String pickTitle(Map<String, dynamic> m) {
  return (m['title'] ?? m['name'] ?? m['seriesTitle'] ?? m['bookName'] ?? '').toString();
}

String pickCover(Map<String, dynamic> m) {
  return (m['cover'] ?? m['thumb'] ?? m['poster'] ?? m['coverUrl'] ?? m['thumbUrl'] ?? '').toString();
}

int pickEpisodeCount(Map<String, dynamic> m) {
  final v = m['episodeCount'] ?? m['episodesCount'] ?? m['totalEpisodes'] ?? m['count'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

bool pickHasMore(Map<String, dynamic> m) {
  final v = m['more'] ?? m['hasMore'] ?? m['has_more'];
  return v == true || v == 1 || v == 'true';
}

int pickNextOffset(Map<String, dynamic> m, int fallback) {
  final v = m['next'] ?? m['nextOffset'] ?? m['next_offset'];
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

String pickSeasonLabel(Map<String, dynamic> s, int fallbackIndex) {
  final numVal = int.tryParse((s['seasonNumber'] ?? s['season'] ?? s['index'] ?? '').toString()) ?? (fallbackIndex + 1);
  final base = '第 $numVal 季';
  final title = (s['title'] ?? s['name'] ?? '').toString();
  if (numVal > 1 && (title.contains('之') || title.contains('番外'))) {
    final m = RegExp(r'(?:之|番外)([^第\s]{1,8})').firstMatch(title);
    if (m != null && m.group(1) != null) {
      return '$base · ${m.group(1)}';
    }
  }
  return base;
}
