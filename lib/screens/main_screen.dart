import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/widgets/nav_icons.dart';
import '../theme/app_theme.dart';
import 'cookbook_screen.dart';
import 'orders_screen.dart';
import 'products_screen.dart';
import 'settings_screen.dart';
import 'warehouse_screen.dart';

/// Главный экран: нижняя навигация из 5 вкладок + плавный свайп (PageView).
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  final PageController _pageController = PageController();
  int _currentIndex = 0;

  static const _screens = [
    OrdersScreen(),
    CookbookScreen(),
    ProductsScreen(),
    WarehouseScreen(),
    SettingsScreen(),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _onTabTapped(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: (index) => setState(() => _currentIndex = index),
        children: _screens,
      ),
      // Тонкая линия-разделитель отделяет белую панель от фона экрана.
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: c.card,
          border: Border(
            top: BorderSide(color: c.cardBorder, width: 1),
          ),
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: _onTabTapped,
          items: [
            BottomNavigationBarItem(
              icon: BanquetNavIcon(
                type: BanquetTabIconType.orders,
                isActive: _currentIndex == 0,
              ),
              activeIcon: const BanquetNavIcon(
                type: BanquetTabIconType.orders,
                isActive: true,
              ),
              label: 'Заказы',
            ),
            BottomNavigationBarItem(
              icon: BanquetNavIcon(
                type: BanquetTabIconType.recipes,
                isActive: _currentIndex == 1,
              ),
              activeIcon: const BanquetNavIcon(
                type: BanquetTabIconType.recipes,
                isActive: true,
              ),
              // Короткая подпись, чтобы вкладка не обрезалась на узких экранах.
              label: 'Кулинария',
            ),
            BottomNavigationBarItem(
              icon: BanquetNavIcon(
                type: BanquetTabIconType.products,
                isActive: _currentIndex == 2,
              ),
              activeIcon: const BanquetNavIcon(
                type: BanquetTabIconType.products,
                isActive: true,
              ),
              label: 'Продукты',
            ),
            BottomNavigationBarItem(
              icon: Icon(
                LucideIcons.warehouse,
                size: 24,
                color: _currentIndex == 3 ? c.accent : c.textSecondary,
              ),
              activeIcon: Icon(
                LucideIcons.warehouse,
                size: 24,
                color: c.accent,
              ),
              label: 'Склад',
            ),
            BottomNavigationBarItem(
              icon: BanquetNavIcon(
                type: BanquetTabIconType.settings,
                isActive: _currentIndex == 4,
              ),
              activeIcon: const BanquetNavIcon(
                type: BanquetTabIconType.settings,
                isActive: true,
              ),
              label: 'Настройки',
            ),
          ],
        ),
      ),
    );
  }
}