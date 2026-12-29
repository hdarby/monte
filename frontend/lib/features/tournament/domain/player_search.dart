import 'package:monte/core/domain/ai/player_profile.dart';

/// Whether [profile] matches what was typed in the lobby's player search.
///
/// Every word must appear, in any order, in the name or the archetype, so
/// "neg dan" finds Daniel Negreanu and "station" lists the calling stations.
/// An empty query matches everyone.
bool matchesPlayerSearch(PlayerProfile profile, String query) {
  final haystack = '${profile.name} ${profile.archetype.replaceAll('_', ' ')}'
      .toLowerCase();
  return query.toLowerCase().split(RegExp(r'\s+')).every(haystack.contains);
}
