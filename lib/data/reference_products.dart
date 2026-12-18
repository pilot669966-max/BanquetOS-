import '../models/product.dart';

/// Встроенный эталонный справочник продуктов — единый источник истины
/// для нормализации ингредиентов (канонические названия, КБЖУ на 100 г,
/// вес брутто/нетто, вес 1 штуки через grossWeight для штучных продуктов).
///
/// Сидится в box `products` при запуске: добавляются только недостающие
/// записи (по id или каноническому названию), без дублирования.
/// Дальше продукты ведёт пользователь (цены, уточнение весов), но
/// канонические названия и КБЖУ остаются отправной точкой сопоставления.
class ReferenceProducts {
  ReferenceProducts._();

  static Product _solid(
    String id,
    String name, {
    String category = Product.defaultCategory,
    double gross = 1000,
    double netto = 1000,
    double kcal = 0,
    double protein = 0,
    double fat = 0,
    double carbs = 0,
  }) =>
      Product(
        id: id,
        name: name,
        category: category,
        unit: ProductUnit.gram,
        grossWeight: gross,
        nettoWeight: netto,
        kcal: kcal,
        protein: protein,
        fat: fat,
        carbs: carbs,
      );

  static Product _liquid(
    String id,
    String name, {
    String category = Product.defaultCategory,
    double kcal = 0,
    double protein = 0,
    double fat = 0,
    double carbs = 0,
  }) =>
      Product(
        id: id,
        name: name,
        category: category,
        unit: ProductUnit.milliliter,
        kcal: kcal,
        protein: protein,
        fat: fat,
        carbs: carbs,
      );

  static List<Product> all() => [
        // --- Яйцо и его производные (разделение Желток/Белок обязательно) ---
        Product(
          id: 'ref_egg',
          name: 'Яйцо куриное',
          category: 'Прочее',
          unit: ProductUnit.piece,
          priceBase: PriceBase.perUnit,
          grossWeight: 60,
          nettoWeight: 52,
          kcal: 157,
          protein: 12.7,
          fat: 11.5,
          carbs: 0.7,
        ),
        _solid('ref_yolk', 'Желток яичный', category: 'Прочее', kcal: 322, protein: 16.2, fat: 26.5, carbs: 3.6),
        _solid('ref_white', 'Белок яичный', category: 'Прочее', kcal: 48, protein: 11.1, fat: 0.2, carbs: 0.7),

        // --- Жиры / масла ---
        _solid('ref_butter82', 'Масло сливочное 82.5%', category: 'Молочные продукты', kcal: 748, protein: 0.6, fat: 82.5, carbs: 0.8),
        _liquid('ref_oil_sunflower', 'Масло подсолнечное рафинированное', category: 'Масла и соусы', kcal: 899, fat: 99.9),
        _liquid('ref_oil_olive', 'Масло оливковое', category: 'Масла и соусы', kcal: 898, fat: 99.8),

        // --- Мука ---
        _solid('ref_flour_hs', 'Мука пшеничная высший сорт', category: 'Бакалея и крупы', kcal: 334, protein: 10.8, fat: 1.3, carbs: 69.9),
        _solid('ref_flour_rye', 'Мука ржаная', category: 'Бакалея и крупы', kcal: 298, protein: 8.9, fat: 1.7, carbs: 61.5),

        // --- Молочная группа ---
        _liquid('ref_cream20', 'Сливки 20%', category: 'Молочные продукты', kcal: 205, protein: 2.8, fat: 20, carbs: 3.7),
        _liquid('ref_cream33', 'Сливки 33%', category: 'Молочные продукты', kcal: 322, protein: 2.2, fat: 33, carbs: 3.1),
        _liquid('ref_milk25', 'Молоко 2.5%', category: 'Молочные продукты', kcal: 52, protein: 2.8, fat: 2.5, carbs: 4.7),
        _liquid('ref_milk32', 'Молоко 3.2%', category: 'Молочные продукты', kcal: 59, protein: 2.9, fat: 3.2, carbs: 4.7),

        // --- Сыпучие / базовые ---
        _solid('ref_sugar', 'Сахар-песок', category: 'Бакалея и крупы', kcal: 399, carbs: 99.8),
        _solid('ref_salt', 'Соль поваренная', category: 'Специи и зелень'),

        // --- Мясо / птица ---
        _solid('ref_chicken', 'Куриное филе', category: 'Мясо и птица', kcal: 113, protein: 23.6, fat: 1.9, carbs: 0.4),
        _solid('ref_pork', 'Свинина (окорок)', category: 'Мясо и птица', kcal: 261, protein: 16, fat: 21),
        _solid('ref_beef', 'Говядина (лопатка)', category: 'Мясо и птица', kcal: 187, protein: 18.9, fat: 12.4),

        // --- Овощи (с процентом отхода брутто/нетто) ---
        _solid('ref_onion', 'Лук репчатый', category: 'Овощи и фрукты', gross: 1000, netto: 850, kcal: 41, protein: 1.4, fat: 0.2, carbs: 8.2),
        _solid('ref_carrot', 'Морковь', category: 'Овощи и фрукты', gross: 1000, netto: 800, kcal: 35, protein: 1.3, fat: 0.1, carbs: 6.9),
        _solid('ref_potato', 'Картофель', category: 'Овощи и фрукты', gross: 1000, netto: 750, kcal: 77, protein: 2, fat: 0.4, carbs: 16.3),
      ];
}
