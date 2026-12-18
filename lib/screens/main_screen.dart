import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'cookbook_screen.dart';
import 'orders_screen.dart';
import 'products_screen.dart';
import 'settings_screen.dart';

/// Главный экран: нижняя навигация из 4 вкладок + плавный свайп (PageView).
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
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: (index) => setState(() => _currentIndex = index),
        children: _screens,
      ),
      // Тонкая линия-разделитель отделяет белую панель от фона экрана.
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.card,
          border: Border(top: kCardBorderSide),
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: _onTabTapped,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(LucideIcons.receipt),
              activeIcon: Icon(LucideIcons.receipt),
              label: 'Заказы',
            ),
            BottomNavigationBarItem(
              icon: Icon(LucideIcons.bookOpen),
              activeIcon: Icon(LucideIcons.bookOpen),
              // Короткая подпись, чтобы вкладка не обрезалась на узких экранах.
              label: 'Кулинария',
            ),
            BottomNavigationBarItem(
              icon: Icon(LucideIcons.package),
              activeIcon: Icon(LucideIcons.package),
              label: 'Продукты',
            ),
            BottomNavigationBarItem(
              icon: Icon(LucideIcons.settings),
              activeIcon: Icon(LucideIcons.settings),
              label: 'Настройки',
            ),
          ],
        ),
      ),
    );
  }
}