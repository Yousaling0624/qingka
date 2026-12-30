import '../data/food_categories.dart';
import '../data/meal_combos.dart';
import '../db/app_database.dart';

/// Pure name-matching logic for resolving AI / typed dish names to bundled
/// food-library rows.
///
/// Keeps exact (`findFoodByName`) and brand-prefix suffix
/// (`findFoodByNameLoose`) priority, then falls back to a conservative
/// token/overlap score that handles:
/// - missing brand prefixes (`大皇堡辣味汉堡` → `汉堡王大皇堡（天椒）`)
/// - brand aliases / packaging text (`BURGER KING WHOPPER` → 汉堡王…)
/// - spicy / flavour modifier synonyms (`辣味` ≈ `天椒`, `芝士` ≈ `干酪`)
/// - wrapper noise (`大皇堡辣味汉堡` vs `大皇堡`)
///
/// Size / portion specs (`小` vs `大`, `双层` vs `三层`, `中杯` vs `大杯`) are
/// treated as hard constraints: a query naming one spec never silently binds
/// to a conflicting spec, and ambiguous near-ties return null.
/// One scored library candidate returned by [FoodNameMatcher.matchTopK].
class FoodMatchCandidate {
  const FoodMatchCandidate({
    required this.food,
    required this.score,
    required this.kind,
  });

  final Food food;
  final double score;

  /// `exact` | `combo` | `loose` | `score` | `decomposed`.
  final String kind;
}

class FoodNameMatcher {
  const FoodNameMatcher._();

  /// Canonical brand → aliases (lowercase/space-insensitive).
  static const Map<String, List<String>> brandAliases = {
    '汉堡王': ['汉堡王', 'burgerking', 'burger king'],
    '麦当劳': ['麦当劳', 'mcdonalds', "mcdonald's", 'mcdonald', '金拱门'],
    '肯德基': ['肯德基', 'kfc'],
    '星巴克': ['星巴克', 'starbucks'],
    '瑞幸': ['瑞幸', 'luckin'],
    '喜茶': ['喜茶', 'heytea'],
    '奈雪': ['奈雪', '奈雪的茶'],
    '霸王茶姬': ['霸王茶姬', 'chagee'],
    '蜜雪冰城': ['蜜雪冰城', 'mixue'],
    '必胜客': ['必胜客', 'pizzahut'],
    '达美乐': ['达美乐', 'dominos', "domino's"],
    '萨莉亚': ['萨莉亚', 'saizeriya'],
    '德克士': ['德克士', 'dicos'],
    '华莱士': ['华莱士', 'wallace'],
    '塔斯汀': ['塔斯汀', 'tastien'],
    '赛百味': ['赛百味', 'subway'],
    '海底捞': ['海底捞', 'haidilao'],
    '呷哺呷哺': ['呷哺呷哺', '呷哺'],
    '杨国福': ['杨国福'],
    '张亮': ['张亮'],
    '吉野家': ['吉野家', 'yoshinoya'],
    '食其家': ['食其家', 'sukiya'],
    '和府捞面': ['和府捞面'],
    '味千拉面': ['味千拉面', '味千'],
    '永和大王': ['永和大王'],
    '山姆': ['山姆', "sam's"],
    '盒马': ['盒马'],
    '开市客': ['开市客', 'costco'],
    '库迪': ['库迪', 'cotti'],
    '茶百道': ['茶百道'],
    '书亦烧仙草': ['书亦烧仙草', '书亦'],
    '古茗': ['古茗'],
    '沪上阿姨': ['沪上阿姨'],
    '正新鸡排': ['正新鸡排'],
    '好利来': ['好利来'],
    '鲜芋仙': ['鲜芋仙'],
    '尊宝比萨': ['尊宝比萨'],
    '棒约翰': ['棒约翰', 'papajohns'],
    '奥乐齐': ['奥乐齐', 'aldi'],
    'dq': ['dq'],
    'tims': ['tims', 'tims咖啡'],
    'coco': ['coco', '都可'],
    '一点点': ['一点点'],
  };

  /// Wrapper / packaging noise stripped only when forming comparison tokens.
  static const List<String> _noiseWords = [
    '口味',
    '风味',
    '味道',
    '同款',
    '经典款',
    '招牌款',
    '新品',
  ];

  /// Synonym groups for taste / ingredient modifiers.
  static const List<List<String>> _modifierSynonymGroups = [
    ['天椒', '辣味', '香辣', '麻辣', '特辣', '微辣', '火辣', '辣味堡', '辣'],
    ['芝士', '干酪', '起司'],
    ['烟熏', '烟熏味'],
    ['培根'],
    ['番茄', '西红柿'],
    ['欧姆蛋'],
  ];

  /// Generic category words that alone never identify a specific dish.
  /// `皇堡` is intentionally NOT here: it is part of Burger King's signature
  /// product name (`大皇堡`), unlike generic `汉堡`.
  static const List<String> _genericWords = [
    '中国汉堡',
    '汉堡包',
    '汉堡',
    '米饭',
    '盖饭',
    '炒饭',
    '套餐',
    '拌饭',
    '面条',
    '汤面',
    '拌面',
    '拉面',
    '米线',
    '粥',
    '饮品',
    '饮料',
    '奶茶',
    '咖啡',
    '小吃',
    '零食',
    '甜品',
    '蛋糕',
    '面包',
    '鸡肉',
    '牛肉',
    '猪肉',
    '蔬菜',
    '沙拉',
    '餐',
    '份',
    '汤',
  ];

  /// Compound size / layer / cup tokens, checked before single-char sizes.
  static const List<String> _compoundSpecTokens = [
    '超大杯',
    '大杯',
    '中杯',
    '小杯',
    '超大',
    '特大',
    '双层',
    '三层',
    '四层',
    '单层',
    '迷你',
    '大份',
    '中份',
    '小份',
  ];

  static final Map<String, String> _brandLookup = {
    for (final entry in brandAliases.entries)
      for (final alias in entry.value) _compact(alias): entry.key,
  };

  static final List<String> _brandAliasesSorted = _brandLookup.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  /// Composite / finished-dish category families. A query naming one of these
  /// is a finished product and must never auto-bind to a raw single ingredient
  /// (e.g. `金枪鱼三明治` -> `金枪鱼`, `鸡扒三明治` -> `生菜`).
  static const Map<String, List<String>> _categoryFamilies = {
    'burger': [
      '中国汉堡',
      '汉堡包',
      '汉堡',
      '巨无霸',
      '鸡腿堡',
      '鸡排堡',
      '牛堡',
      '鱼堡',
      '麦香鱼',
      '麦辣鸡翅',
      '麦乐鸡',
      '堡',
    ],
    'sandwich': ['三明治', '帕尼尼', '贝果', '麦芬', '可颂'],
    'bread': ['面包', '吐司'],
    'rice': [
      '盖浇饭',
      '盖饭',
      '炒饭',
      '拌饭',
      '焖饭',
      '烩饭',
      '卤肉饭',
      '咖喱饭',
      '煲仔饭',
      '饭团',
      '饭',
    ],
    'riceball': ['饭团'],
    'bento': ['便当', '套餐'],
    'pizza': ['披萨', '比萨'],
    'salad': ['沙拉', '色拉'],
    'wrap': ['卷饼', '百味卷', '春卷', '鸡肉卷', '肉卷', '卷'],
    'dumpling': ['小笼包', '汤包', '生煎包', '包子', '水饺', '煎饺', '蒸饺', '饺子', '馄饨', '云吞'],
    'noodle': [
      '方便面',
      '意大利面',
      '意面',
      '拉面',
      '拌面',
      '汤面',
      '炒面',
      '面条',
      '面',
      '米线',
      '河粉',
      '米粉',
      '粉丝',
    ],
    'porridge': ['粥'],
    'soup': ['汤'],
    'pie': ['蛋挞', '派'],
    'cake': ['蛋糕'],
    'milkTea': ['奶茶'],
    'coffee': ['咖啡', '拿铁', '卡布奇诺', '澳白'],
    'hotpot': ['麻辣烫', '麻辣香锅', '冒菜', '关东煮', '火锅', '串串'],
    'stirfry': ['炒'],
    'stew': ['炖', '烧', '焖', '卤'],
    'dessert': ['粽子', '月饼', '布丁', '冰淇淋', '圣代', '奶昔'],
    'sushi': ['寿司'],
  };

  /// Words that look like category keywords but are raw / staple ingredients
  /// (masked before category detection).
  static const List<String> _rawCompoundMasks = [
    '卷心菜',
    '面粉',
    '粉条',
    '粉皮',
    '面筋',
    '汤圆',
    '米饭',
    '白米饭',
    '白饭',
    '糙米饭',
    '面条',
  ];

  static const Set<String> _rawCategories = {
    FoodCategories.vegetable,
    FoodCategories.fruit,
    FoodCategories.protein,
    FoodCategories.seafood,
    FoodCategories.soyDairy,
    FoodCategories.seasoning,
  };

  static const List<String> _rawStapleWords = [
    '米饭',
    '白米饭',
    '白饭',
    '糙米饭',
    '面条',
    '面粉',
    '土豆',
    '玉米',
    '红薯',
    '紫薯',
    '燕麦',
    '小米',
    '大米',
    '糯米',
    '糙米',
    '黑米',
    '红豆',
    '绿豆',
    '薏米',
    '藜麦',
    '荞麦',
    '淀粉',
    '年糕',
    '馒头',
    '大饼',
    '油条',
    '粉丝',
    '米粉',
    '粉条',
  ];

  static const List<String> _rawIngredientNames = [
    '生菜',
    '金枪鱼',
    '鸡蛋',
    '鸡胸肉',
    '鸡腿',
    '鸡扒',
    '鸡排',
    '鸡肉',
    '牛肉',
    '猪肉',
    '羊肉',
    '鸭肉',
    '鱼肉',
    '虾仁',
    '三文鱼',
    '鳕鱼',
    '番茄',
    '西红柿',
    '黄瓜',
    '土豆',
    '玉米',
    '米饭',
    '面粉',
    '卷心菜',
    '白菜',
    '西兰花',
    '菠菜',
    '芹菜',
    '茄子',
    '青椒',
    '辣椒',
    '洋葱',
    '胡萝卜',
    '蘑菇',
    '香菇',
    '豆腐',
    '牛奶',
    '苹果',
    '香蕉',
    '橙子',
    '草莓',
    '蓝莓',
    '葡萄',
    '西瓜',
    '燕麦',
    '小米',
    '大米',
    '糯米',
    '糙米',
    '红薯',
    '紫薯',
    '山药',
    '南瓜',
    '豆芽',
    '粉丝',
    '米粉',
    '粉条',
    '年糕',
    '馒头',
    '油条',
    '大饼',
  ];

  /// Packaged / processed product hints that override raw-ingredient status
  /// (e.g. `金枪鱼罐头（水浸）` is a packaged product, not raw tuna).
  static const List<String> _packagedProductKeywords = [
    '罐头',
    '薯片',
    '饼干',
    '巧克力',
    '坚果',
    '果干',
    '肉干',
    '纯牛奶',
    '酸奶',
    '奶粉',
    '豆奶',
    '果汁',
    '汽水',
    '矿泉水',
    '饮用水',
    '饮料',
    '茶饮',
    '方便面',
    '速食',
    '自热',
    '麦片',
    '燕麦片',
    '即食',
    '包装',
    '袋装',
    '盒装',
    '瓶装',
    '杯装',
    '薯条',
    '爆米花',
    '辣条',
    '果冻',
  ];

  static final List<(String keyword, String family)> _categoryKeywords = () {
    final all = <(String, String)>[];
    for (final entry in _categoryFamilies.entries) {
      for (final kw in entry.value) {
        all.add((_compact(kw), entry.key));
      }
    }
    all.sort((a, b) => b.$1.length.compareTo(a.$1.length));
    return all;
  }();

  static const Map<String, String> _overlapProtectedWords = {
    '皇堡': 'A',
    '巨无霸': 'B',
    '麦香鱼': 'C',
    '麦辣鸡翅': 'D',
    '麦乐鸡': 'E',
  };

  static String _stripAllBrands(String text) {
    var out = _compact(text);
    for (final alias in _brandAliasesSorted) {
      if (alias.isNotEmpty) out = out.replaceAll(alias, '');
    }
    return out;
  }

  /// Whether [text] contains a known chain brand alias.
  static bool hasBrandAlias(String text) => _extractBrand(text) != null;

  /// Whether [text] names a packaged / processed product.
  static bool containsPackagedProductKeyword(String text) {
    final core = _stripAllBrands(text);
    if (core.isEmpty) return false;
    return _packagedProductKeywords.any(core.contains);
  }

  static Set<String> _familiesIn(String name) {
    var text = _stripAllBrands(name);
    for (final mask in _rawCompoundMasks) {
      text = text.replaceAll(_compact(mask), '□');
    }
    final families = <String>{};
    for (final (keyword, family) in _categoryKeywords) {
      if (keyword.isNotEmpty && text.contains(keyword)) {
        families.add(family);
        text = text.replaceAll(keyword, '□');
      }
    }
    return families;
  }

  /// Whether [name] names a composite / finished dish or packaged product
  /// (e.g. 三明治、汉堡、盖饭、沙拉、奶茶、番茄炒蛋).
  static bool isCompositeDishName(String name) => _familiesIn(name).isNotEmpty;

  /// Whether two names carry conflicting composite categories (e.g.
  /// `金枪鱼三明治` vs `金枪鱼饭团`, `汉堡` vs `沙拉`).
  static bool hasCompositeCategoryConflict(String a, String b) {
    final fa = _familiesIn(a);
    final fb = _familiesIn(b);
    if (fa.isEmpty || fb.isEmpty) return false;
    return fa.intersection(fb).isEmpty;
  }

  /// Whether [name] is a raw single ingredient / base staple that must never
  /// replace a composite dish or product.
  static bool isRawIngredient(String name, {String? category}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final core = _stripAllBrands(trimmed);
    if (core.isEmpty) return false;
    if (isCompositeDishName(trimmed)) return false;
    if (_packagedProductKeywords.any(core.contains)) return false;
    final cat = category?.trim() ?? '';
    if (_rawCategories.contains(cat)) return true;
    if (_rawStapleWords.any(core.contains)) return true;
    for (final raw in _rawIngredientNames) {
      final key = _compact(raw);
      if (key.isNotEmpty && core.contains(key)) return true;
    }
    return false;
  }

  /// Whether [name] is only a generic category / too short to identify a
  /// specific product (e.g. `三明治`, `汉堡`, `米饭`, `薯片`).
  static bool isBareCategoryName(String name) {
    final compact = _compact(name);
    if (compact.isEmpty) return false;
    if (compact.length <= 2) return true;
    if (_genericWords.any((w) => _compact(w) == compact)) return true;
    for (final entry in _categoryFamilies.values) {
      for (final kw in entry) {
        if (_compact(kw) == compact) return true;
      }
    }
    return false;
  }

  /// Whether a library row is safe to surface as an OCR auto-override
  /// candidate: a specific finished product, never a raw ingredient or bare
  /// category label.
  static bool isSpecificOcrProduct(String name, {String? category}) {
    if (isRawIngredient(name, category: category)) return false;
    return !isBareCategoryName(name);
  }

  static String _longestCommonSubstring(String a, String b) {
    if (a.isEmpty || b.isEmpty) return '';
    var best = 0;
    var bestEndA = 0;
    final dp = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      var prev = 0;
      for (var j = 1; j <= b.length; j++) {
        final temp = dp[j];
        if (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)) {
          dp[j] = prev + 1;
          if (dp[j] > best) {
            best = dp[j];
            bestEndA = i;
          }
        } else {
          dp[j] = 0;
        }
        prev = temp;
      }
    }
    return best == 0 ? '' : a.substring(bestEndA - best, bestEndA);
  }

  /// Identity text used for OCR-vs-model semantic overlap: brands, generic
  /// words, category words, modifiers, specs and punctuation are removed so
  /// only the product-specific core remains.
  static String _overlapIdentity(String raw) {
    var text = _cleanComparisonText(_stripAllBrands(raw));
    for (final entry in _overlapProtectedWords.entries) {
      text = text.replaceAll(_compact(entry.key), entry.value);
    }
    for (final group in _modifierSynonymGroups) {
      for (final word in group) {
        final w = _compact(word);
        if (w.isNotEmpty) text = text.replaceAll(w, '');
      }
    }
    for (final (keyword, _) in _categoryKeywords) {
      if (keyword.isNotEmpty) text = text.replaceAll(keyword, '');
    }
    for (final word in _genericWords) {
      final w = _compact(word);
      if (w.isNotEmpty) text = text.replaceAll(w, '');
    }
    for (final token in _compoundSpecTokens) {
      text = text.replaceAll(token, '');
    }
    return text.replaceAll(RegExp(r'[^一-鿿a-zA-Z0-9]'), '');
  }

  /// Whether two dish names share a distinctive product identity (not merely
  /// a category word such as `三明治` or `汉堡`).
  static bool namesHighlyOverlap(String a, String b) {
    final ia = _overlapIdentity(a);
    final ib = _overlapIdentity(b);
    if (ia.isEmpty || ib.isEmpty) return false;
    if (ia == ib) return true;
    if (ia.contains(ib) || ib.contains(ia)) return true;
    return _longestCommonSubstring(ia, ib).length >= 2;
  }

  static String _compact(String value) => MealComboLibrary.normalize(value);

  static ({String base, List<String> brackets}) _splitBrackets(String raw) {
    final brackets = <String>[];
    final buffer = StringBuffer();
    final regex = RegExp(r'[（(]([^）)]*)[）)]');
    var last = 0;
    for (final match in regex.allMatches(raw)) {
      buffer.write(raw.substring(last, match.start));
      final inside = raw.substring(match.start + 1, match.end - 1).trim();
      if (inside.isNotEmpty) brackets.add(inside);
      last = match.end;
    }
    buffer.write(raw.substring(last));
    return (base: buffer.toString(), brackets: brackets);
  }

  static String? _extractBrand(String text) {
    final compact = _compact(text);
    for (final alias in _brandAliasesSorted) {
      if (alias.isNotEmpty && compact.contains(alias)) {
        return _brandLookup[alias];
      }
    }
    return null;
  }

  static String _stripBrand(String text) {
    var out = _compact(text);
    for (final alias in _brandAliasesSorted) {
      if (alias.isNotEmpty && out.startsWith(alias)) {
        out = out.substring(alias.length);
        break;
      }
    }
    return out;
  }

  static Set<String> _modifiersIn(String text) {
    final compact = _compact(text);
    final result = <String>{};
    for (var i = 0; i < _modifierSynonymGroups.length; i++) {
      for (final word in _modifierSynonymGroups[i]) {
        if (compact.contains(_compact(word))) {
          result.add('m$i');
          break;
        }
      }
    }
    return result;
  }

  static Set<String> _specsIn(String text) {
    final compact = _compact(text);
    final found = <String>{};
    for (final token in _compoundSpecTokens) {
      if (compact.contains(token)) found.add(token);
    }
    final hasCup = found.any((s) => s.endsWith('杯'));
    if (!hasCup && !found.contains('超大') && !found.contains('特大')) {
      for (final token in ['大', '中', '小']) {
        if (compact.contains(token)) found.add(token);
      }
    }
    return found;
  }

  static bool _hasAny(Set<String> s, List<String> tokens) =>
      tokens.any(s.contains);

  static bool _specsConflict(Set<String> a, Set<String> b) {
    // Size family (杯 size excluded because it only conflicts with 杯 size).
    const sizeGroup = ['超大', '特大', '大', '中', '小', '迷你'];
    const cupGroup = ['超大杯', '大杯', '中杯', '小杯'];
    const layerGroup = ['单层', '双层', '三层', '四层'];
    const portionGroup = ['大份', '中份', '小份'];

    bool disjoint(List<String> group) =>
        _hasAny(a, group) && _hasAny(b, group) && a.intersection(b).isEmpty;

    if (disjoint(sizeGroup) || disjoint(cupGroup)) return true;
    // Cup size implies its bare size too (`大杯` vs `小`).
    if (_hasAny(a, cupGroup) && _hasAny(b, sizeGroup)) {
      final aBare = _bareSizeOfCup(a);
      if (aBare != null && _hasAny(b, [aBare])) return false;
      if (!_hasAny(b, _bareSizeOfCupList(a))) return true;
    }
    if (_hasAny(b, cupGroup) && _hasAny(a, sizeGroup)) {
      if (!_hasAny(a, _bareSizeOfCupList(b))) return true;
    }
    if (disjoint(layerGroup) || disjoint(portionGroup)) return true;
    return false;
  }

  static String? _bareSizeOfCup(Set<String> s) {
    if (s.contains('超大杯')) return '超大';
    if (s.contains('大杯')) return '大';
    if (s.contains('中杯')) return '中';
    if (s.contains('小杯')) return '小';
    return null;
  }

  static List<String> _bareSizeOfCupList(Set<String> s) {
    final bare = _bareSizeOfCup(s);
    if (bare == null) return const [];
    // 超大杯 also implies 大, 特大.
    return bare == '超大' ? ['超大', '特大'] : [bare];
  }

  static String _cleanComparisonText(String text) {
    var compact = _compact(text);
    // Strip packaging / count digits (e.g. "3 2 辣" printed on wrappers).
    compact = compact.replaceAll(
      RegExp(r'\d+(?:\.\d+)?(ml|l|g|kg|寸|块|只|个)?'),
      '',
    );
    for (final noise in _noiseWords) {
      compact = compact.replaceAll(noise, '');
    }
    return compact;
  }

  static String _stripGeneric(String value) {
    var out = value;
    final generic = _genericWords.map(_compact).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var changed = true;
    while (changed && out.isNotEmpty) {
      changed = false;
      for (final word in generic) {
        if (word.isEmpty) continue;
        if (out.startsWith(word) && out.length > word.length) {
          out = out.substring(word.length);
          changed = true;
          break;
        }
        if (out.endsWith(word) && out.length > word.length) {
          out = out.substring(0, out.length - word.length);
          changed = true;
          break;
        }
      }
    }
    return out;
  }

  static List<String> _bigrams(String value) {
    if (value.length < 2) return value.isEmpty ? const [] : [value];
    return [
      for (var i = 0; i < value.length - 1; i++) value.substring(i, i + 2),
    ];
  }

  static double _diceSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    final gramsA = _bigrams(a);
    final gramsB = _bigrams(b);
    final pool = List<String>.from(gramsB);
    var overlap = 0;
    for (final gram in gramsA) {
      final index = pool.indexOf(gram);
      if (index >= 0) {
        overlap++;
        pool.removeAt(index);
      }
    }
    return 2 * overlap / (gramsA.length + gramsB.length);
  }

  /// Longest shared contiguous substring (>= 2 chars) that still contains a
  /// non-generic identity character (so `皇堡` or `汉堡` alone is rejected).
  static String? _sharedDistinctiveCore(String a, String b) {
    var best = 0;
    var bestEndA = 0;
    final dp = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      var prev = 0;
      for (var j = 1; j <= b.length; j++) {
        final temp = dp[j];
        if (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)) {
          dp[j] = prev + 1;
          if (dp[j] > best) {
            best = dp[j];
            bestEndA = i;
          }
        } else {
          dp[j] = 0;
        }
        prev = temp;
      }
    }
    if (best < 2) return null;
    final sub = a.substring(bestEndA - best, bestEndA);
    final identity = _identityText(sub);
    // A shared run must carry at least 3 chars of non-generic identity
    // (e.g. 大皇堡, 巨无霸, 麦旋风) so `玉米` inside `猪肉玉米包` or `鸡腿`
    // inside `香辣鸡腿堡` cannot bind to unrelated rows.
    return identity.length >= 3 ? sub : null;
  }

  static String _identityText(String sub) {
    var identity = _stripGeneric(_compact(sub));
    // Strip modifier words too: sharing only `辣味` or `芝士` (with generic
    // wrappers) is not sharing a product identity.
    for (final group in _modifierSynonymGroups) {
      for (final word in group) {
        final w = _compact(word);
        if (w.isNotEmpty) identity = identity.replaceAll(w, '');
      }
    }
    // Strip size/layer words inside the shared run (`双层` + `皇堡` -> `皇堡` -> ``).
    for (final token in _compoundSpecTokens) {
      identity = identity.replaceAll(token, '');
    }
    return identity;
  }

  static Set<String> _allModifiers(String raw) {
    final parts = _splitBrackets(raw);
    return {
      ..._modifiersIn(parts.base),
      ...parts.brackets.expand(_modifiersIn),
    };
  }

  static Set<String> _allSpecs(String raw) {
    final parts = _splitBrackets(raw);
    return {..._specsIn(parts.base), ...parts.brackets.expand(_specsIn)};
  }

  /// Scores how well bundled [candidateName] matches [query].
  ///
  /// Returns null when disqualified (conflicting spec/brand, non-bundled
  /// source, or missing distinctive core identity).
  static double? scoreCandidate({
    required String query,
    String? brandHint,
    required String candidateName,
    required String candidateSource,
    bool allowCustom = false,
    String? candidateCategory,
  }) {
    if (!allowCustom && !AppDatabase.isBundledFoodSource(candidateSource)) {
      return null;
    }
    final splitQuery = _splitBrackets(query);
    final splitCandidate = _splitBrackets(candidateName);

    final hintBrand = brandHint == null ? null : _extractBrand(brandHint);
    final queryBrand = _extractBrand(query) ?? hintBrand;
    final candBrand = _extractBrand(splitCandidate.base);
    if (queryBrand != null && candBrand != null && queryBrand != candBrand) {
      return null;
    }

    final qSpecs = _allSpecs(query);
    final cSpecs = _allSpecs(candidateName);
    if (_specsConflict(qSpecs, cSpecs)) return null;

    // Never align a composite / finished dish to a conflicting category or a
    // raw single ingredient (e.g. 金枪鱼三明治 -> 金枪鱼, 鸡扒三明治 -> 生菜).
    if (hasCompositeCategoryConflict(query, candidateName)) return null;

    final qMods = _allModifiers(query);
    final cMods = _allModifiers(candidateName);

    final qClean = _cleanComparisonText(_stripBrand(splitQuery.base));
    final cClean = _cleanComparisonText(_stripBrand(splitCandidate.base));

    if (isRawIngredient(candidateName, category: candidateCategory)) {
      if (isCompositeDishName(query) || containsPackagedProductKeyword(query)) {
        return null;
      }
      if (qClean != cClean) {
        var remainder = qClean.replaceAll(cClean, '');
        for (final token in _compoundSpecTokens) {
          remainder = remainder.replaceAll(token, '');
        }
        for (final noise in _noiseWords) {
          remainder = remainder.replaceAll(noise, '');
        }
        if (remainder.isNotEmpty) return null;
      }
    }
    // Include bracket flavour text in candidate core when query mentions
    // modifiers, so `大皇堡天椒` and `大皇堡（天椒）` both align.
    final cBracketText = splitCandidate.brackets.join();

    final exactCore =
        qClean == cClean ||
        qClean ==
            _cleanComparisonText(
              cBracketText.isEmpty ? cClean : '$cClean$cBracketText',
            );
    // Containment is only safe when the shorter string is at least 3 chars
    // and covers most of the longer one — otherwise `麦辣鸡腿堡` -> `鸡腿堡`
    // or `猪肉玉米包` -> `玉米` (identity `玉米`, 2 chars inside `猪肉玉米`)
    // silently binds to a generic ingredient.
    final shorterLen = qClean.length <= cClean.length
        ? qClean.length
        : cClean.length;
    final longerLen = qClean.length >= cClean.length
        ? qClean.length
        : cClean.length;
    final containsCore =
        shorterLen >= 3 &&
        shorterLen * 2 >= longerLen &&
        (cClean.contains(qClean) || qClean.contains(cClean)) &&
        _identityText(cClean.contains(qClean) ? qClean : cClean).length >= 3;
    final sharedCore = _sharedDistinctiveCore(qClean, cClean);

    if (!exactCore && !containsCore && sharedCore == null) {
      return null;
    }

    var score = 0.0;
    if (exactCore) {
      score += 100;
    } else if (containsCore) {
      final shorter = qClean.length <= cClean.length ? qClean : cClean;
      final longer = qClean.length <= cClean.length ? cClean : qClean;
      if (shorter.isEmpty) return null;
      score += 70 + 16 * (shorter.length / longer.length);
    } else {
      final ratio = _diceSimilarity(qClean, cClean);
      if (ratio < 0.5) return null;
      score += 38 + 30 * ratio;
    }

    // Modifier overlap: matching modifiers (辣味/天椒) lift flavoured variants
    // above plain rows; a query modifier absent on the candidate penalizes.
    final sharedMods = qMods.intersection(cMods).length;
    final extraCandMods = cMods.difference(qMods).length;
    final missingQueryMods = qMods.difference(cMods).length;
    score += sharedMods * 28;
    score -= extraCandMods * 4;
    score -= missingQueryMods * 18;
    if (qMods.isNotEmpty && cMods.isEmpty) score -= 16;

    // Brand agreement.
    if (queryBrand != null && candBrand != null && queryBrand == candBrand) {
      score += 22;
    } else if (candBrand != null && queryBrand == null) {
      score += 2;
    }

    // Plain row wins when the query did not express a modifier/spec variant.
    final candHasBrackets = splitCandidate.brackets.isNotEmpty;
    final qHasBrackets = splitQuery.brackets.isNotEmpty;
    if (!candHasBrackets) {
      if (qMods.isEmpty) score += 12;
    } else if (!qHasBrackets && qMods.isEmpty) {
      score -= 4;
    }

    // Penalize candidate-only tail words not in the query (e.g. extra toppings).
    final extraChars = cClean.length - qClean.length;
    if (extraChars > 0) score -= extraChars * 2.5;

    return score;
  }

  /// Finds the best library row for [query] (and optional [brandHint] from
  /// packaging / OCR text).
  ///
  /// Priority: exact name → existing loose brand-suffix match (unless query
  /// brand conflicts) → conservative scored match over bundled rows.
  static Future<Food?> matchLibrary(
    AppDatabase db,
    String query, {
    String? brandHint,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return null;
    final exact = await db.findFoodByName(trimmed);
    if (exact != null) return exact;

    final loose = await db.findFoodByNameLoose(trimmed);
    if (loose != null) {
      final hintBrand = brandHint == null ? null : _extractBrand(brandHint);
      final queryBrand = _extractBrand(trimmed) ?? hintBrand;
      final looseBrand = _extractBrand(loose.name);
      if (queryBrand == null ||
          looseBrand == null ||
          looseBrand == queryBrand) {
        return loose;
      }
    }

    final candidates = await _candidatePool(db, trimmed);
    if (candidates.isEmpty) return null;

    final scored = <(Food, double)>[];
    for (final food in candidates) {
      final s = scoreCandidate(
        query: trimmed,
        brandHint: brandHint,
        candidateName: food.name,
        candidateSource: food.source,
        candidateCategory: food.category,
      );
      if (s != null) scored.add((food, s));
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      if (cmp != 0) return cmp;
      return a.$1.name.length.compareTo(b.$1.name.length);
    });

    final bestScore = scored.first.$2;
    if (bestScore < 72) return null;
    final top = scored
        .where((e) => e.$2 >= bestScore - 0.01)
        .map((e) => e.$1)
        .toList();
    if (top.length == 1) return top.first;

    // Ambiguity guard: tied candidates must not disagree on flavour or size.
    final allSame = top.every(
      (food) =>
          _sameSet(_allModifiers(food.name), _allModifiers(top.first.name)) &&
          _sameSet(_allSpecs(food.name), _allSpecs(top.first.name)),
    );
    if (!allSame) return null;
    return top.first;
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  static Future<List<Food>> _candidatePool(AppDatabase db, String query) async {
    final normalized = _compact(_stripBrand(query));
    final tokens = <String>{};
    // Use 3-4 char shingles and 2-char shingles for candidate retrieval; the
    // scorer enforces the strict rules afterwards.
    for (var len = 4; len >= 2; len--) {
      for (var i = 0; i <= normalized.length - len; i++) {
        final token = normalized.substring(i, i + len);
        if (_stripGeneric(token).isNotEmpty || len >= 3) tokens.add(token);
      }
    }
    if (tokens.isEmpty) tokens.add(normalized);
    return db.findBundledFoodCandidates(tokens.toList(), limit: 600);
  }

  /// Ordered Top-K local library candidates for [query].
  ///
  /// Pool includes bundled rows and user custom foods (`isCustom` / `custom`),
  /// never legacy `ai` rows; brand and size/spec conflicts remain hard
  /// exclusions. When direct candidates do not fill [limit], combo / rice-bowl
  /// names are decomposed (e.g. `鸡排盖饭` → `鸡排`) and appended as
  /// `decomposed` suggestions (never auto-bound).
  static Future<List<FoodMatchCandidate>> matchTopK(
    AppDatabase db,
    String query, {
    String? brandHint,
    int limit = 5,
    bool includeCustom = true,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 2 || limit <= 0) return const [];
    final out = <FoodMatchCandidate>[];
    final seenIds = <String>{};

    void add(Food food, double score, String kind, {String? checkQuery}) {
      if (out.length >= limit) return;
      if (seenIds.contains(food.id)) return;
      if (!includeCustom && !AppDatabase.isBundledFoodSource(food.source)) {
        return;
      }
      if (!AppDatabase.isBundledFoodSource(food.source) &&
          food.source != 'custom' &&
          !food.isCustom) {
        return;
      }
      final s = scoreCandidate(
        query: checkQuery ?? trimmed,
        brandHint: brandHint,
        candidateName: food.name,
        candidateSource: food.source,
        allowCustom: true,
        candidateCategory: food.category,
      );
      if (s == null) return;
      seenIds.add(food.id);
      out.add(FoodMatchCandidate(food: food, score: score, kind: kind));
    }

    final exact = await db.findFoodByName(trimmed);
    if (exact != null) add(exact, 120, 'exact');

    final combo = MealComboLibrary.byName(trimmed);
    if (combo != null && out.length < limit) {
      final comboFood = await db.findFoodByName(combo.name);
      if (comboFood != null) {
        // Only exact combo names are high-confidence; partial containment
        // (`秘制鸡丝凉面特调` -> `鸡丝凉面`) stays a suggestion to confirm.
        final isExactCombo = MealComboLibrary.exact(trimmed) != null;
        add(comboFood, 115, isExactCombo ? 'combo' : 'combo_loose');
      }
    }

    if (out.isEmpty || out.first.kind != 'exact') {
      final loose = await db.findFoodByNameLoose(trimmed);
      if (loose != null && !seenIds.contains(loose.id)) {
        final hintBrand = brandHint == null ? null : _extractBrand(brandHint);
        final queryBrand = _extractBrand(trimmed) ?? hintBrand;
        final looseBrand = _extractBrand(loose.name);
        if (queryBrand == null ||
            looseBrand == null ||
            looseBrand == queryBrand) {
          add(loose, 106, 'loose');
        }
      }
    }

    final pool = await _candidatePoolFor(db, trimmed, includeCustom);
    final scored = <FoodMatchCandidate>[];
    for (final food in pool) {
      if (seenIds.contains(food.id)) continue;
      final s = scoreCandidate(
        query: trimmed,
        brandHint: brandHint,
        candidateName: food.name,
        candidateSource: food.source,
        allowCustom: true,
        candidateCategory: food.category,
      );
      if (s != null) {
        scored.add(FoodMatchCandidate(food: food, score: s, kind: 'score'));
      }
    }
    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      final customCmp = (b.food.isCustom ? 1 : 0).compareTo(
        a.food.isCustom ? 1 : 0,
      );
      if (customCmp != 0) return customCmp;
      return a.food.name.length.compareTo(b.food.name.length);
    });
    for (final candidate in scored) {
      add(candidate.food, candidate.score, candidate.kind);
    }

    out.sort((a, b) => b.score.compareTo(a.score));

    if (out.length < limit) {
      final parts = _decomposeParts(trimmed);
      for (final part in parts) {
        final sub = await matchTopK(
          db,
          part,
          brandHint: brandHint,
          limit: limit,
          includeCustom: includeCustom,
        );
        for (final hit in sub) {
          if (out.length >= limit) break;
          if (hit.kind == 'decomposed') continue;
          add(
            hit.food,
            hit.score.clamp(40.0, 75.0).toDouble(),
            'decomposed',
            checkQuery: part,
          );
        }
      }
    }

    return out.take(limit).toList();
  }

  static Future<List<Food>> _candidatePoolFor(
    AppDatabase db,
    String query,
    bool includeCustom,
  ) async {
    final normalized = _compact(_stripBrand(query));
    final tokens = <String>{};
    for (var len = 4; len >= 2; len--) {
      for (var i = 0; i <= normalized.length - len; i++) {
        final token = normalized.substring(i, i + len);
        if (_stripGeneric(token).isNotEmpty || len >= 3) tokens.add(token);
      }
    }
    if (tokens.isEmpty) tokens.add(normalized);
    if (!includeCustom) {
      return db.findBundledFoodCandidates(tokens.toList(), limit: 600);
    }
    return db.findMatchCandidates(tokens.toList(), limit: 600);
  }

  static const _comboSuffixes = ['盖浇饭', '盖饭', '浇汁饭', '拌饭', '套餐', '米饭'];

  static List<String> _decomposeParts(String query) {
    final base = _stripBrand(_splitBrackets(query).base).trim();
    final parts = <String>[];
    for (final suffix in _comboSuffixes) {
      if (base.endsWith(suffix) && base.length - suffix.length >= 2) {
        parts.add(base.substring(0, base.length - suffix.length));
      }
    }
    for (final raw in base.split(RegExp(r'[+＋、和与配]'))) {
      final piece = raw.trim();
      if (piece.length >= 2 && piece != base) parts.add(piece);
    }
    final seen = <String>{};
    return [
      for (final p in parts)
        if (seen.add(p)) p,
    ];
  }

  /// Whether [candidates] contain a single high-confidence winner that is
  /// safe to auto-bind (exact / combo / loose without conflict, or — when
  /// [query] is omitted — a strong score with a clear lead / agreeing ties).
  /// When [query] is given, `score` guesses never auto-bind so mid/low
  /// confidence variants must be confirmed by the user. `decomposed` hits
  /// never count.
  static bool isHighConfidenceMatch(
    List<FoodMatchCandidate> candidates, {
    String? query,
  }) {
    if (candidates.isEmpty) return false;
    final first = candidates.first;
    if (first.kind == 'decomposed') return false;
    if (first.kind == 'exact' ||
        first.kind == 'combo' ||
        first.kind == 'loose') {
      return true;
    }
    if (query != null) return false;
    if (first.score < 80) return false;
    final rivals = candidates
        .where((c) => c.kind != 'decomposed' && first.score - c.score < 12)
        .toList();
    final topMods = _allModifiers(first.food.name);
    final topSpecs = _allSpecs(first.food.name);
    for (final rival in rivals) {
      if (identical(rival, first) || rival.food.id == first.food.id) continue;
      if (first.score - rival.score >= 12) continue;
      if (!_sameSet(topMods, _allModifiers(rival.food.name)) ||
          !_sameSet(topSpecs, _allSpecs(rival.food.name))) {
        return false;
      }
    }
    return true;
  }

  static Food? highConfidenceFood(
    List<FoodMatchCandidate> candidates, {
    String? query,
  }) => isHighConfidenceMatch(candidates, query: query)
      ? candidates.first.food
      : null;
}
