/// Persists the personalities the player has starred as favorites, by stable
/// profile id (so a favorite follows the personality across events, not a seat
/// or a generated name).
abstract class FavoritesRepository {
  Future<Set<String>> load();
  Future<void> save(Set<String> profileIds);
}
