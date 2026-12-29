enum CatalogScoreKind {
  pcCritic('Metacritic · PC critic', '/ 100'),
  ps5Critic('Metacritic · PS5 critic', '/ 100'),
  ps4Critic('Metacritic · PS4 critic', '/ 100'),
  igdb('IGDB · Community', '/ 100'),
  steam('Steam · Positive reviews', '%'),
  rawg('RAWG · Community', '/ 5');

  const CatalogScoreKind(this.label, this.scale);
  final String label, scale;
}

enum MetacriticPlatform {
  pc('PC', CatalogScoreKind.pcCritic),
  ps5('PS5', CatalogScoreKind.ps5Critic),
  ps4('PS4', CatalogScoreKind.ps4Critic);

  const MetacriticPlatform(this.label, this.kind);
  final String label;
  final CatalogScoreKind kind;
}

class CatalogScore {
  const CatalogScore(this.value, this.source, {this.count, this.via});
  final double value;
  final Uri source;
  final int? count;
  final Uri? via;
}
