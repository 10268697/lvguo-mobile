/// 点分语义版本比较（core 版本号形如 `1.2.4`，允许 `v` 前缀与 `+build` 后缀）。
///
/// `lvguo-core` 的 UPDATE_SPEC 要求宿主「以版本较新者为准」：
/// 热更库必须严格高于包内基线才会被加载，否则清掉旧热更避免旧 core 长期覆盖新客户端。
List<int> _parts(String v) {
  final cleaned = v.trim().replaceAll(RegExp(r'^[vV]'), '').split('+').first;
  return cleaned
      .split('.')
      .map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList();
}

/// a 是否严格新于 b；b 为空视为「无基线」，任何非空 a 都算新。
bool semverNewer(String a, String b) {
  if (a.trim().isEmpty) return false;
  if (b.trim().isEmpty) return true;
  final pa = _parts(a);
  final pb = _parts(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (int i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
