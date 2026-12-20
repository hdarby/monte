import 'package:shared_preferences/shared_preferences.dart';

import 'package:monte/features/tournament/domain/favorites_repository.dart';

/// Persists favorites as a string list under one preferences key.
class SharedPrefsFavoritesRepository implements FavoritesRepository {
  static const _key = 'favorite_profile_ids';

  @override
  Future<Set<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_key) ?? const <String>[]).toSet();
  }

  @override
  Future<void> save(Set<String> profileIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, profileIds.toList()..sort());
  }
}
