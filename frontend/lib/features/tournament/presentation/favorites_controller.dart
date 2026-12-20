import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:monte/features/tournament/data/shared_prefs_favorites_repository.dart';
import 'package:monte/features/tournament/domain/favorites_repository.dart';

final favoritesRepositoryProvider = Provider<FavoritesRepository>(
  (ref) => SharedPrefsFavoritesRepository(),
);

/// The set of personalities the player has starred, by profile id.
///
/// An [AsyncNotifier] because the stored set has to be read before anything can
/// be marked; callers that just need the current value use
/// `ref.read(favoritesControllerProvider).value ?? {}`.
class FavoritesController extends AsyncNotifier<Set<String>> {
  @override
  Future<Set<String>> build() => ref.read(favoritesRepositoryProvider).load();

  Future<void> setFavorite(String profileId, bool on) async {
    final next = {...?state.value};
    if (on ? !next.add(profileId) : !next.remove(profileId)) return;
    state = AsyncData(next);
    await ref.read(favoritesRepositoryProvider).save(next);
  }
}

final favoritesControllerProvider =
    AsyncNotifierProvider<FavoritesController, Set<String>>(
      FavoritesController.new,
    );
