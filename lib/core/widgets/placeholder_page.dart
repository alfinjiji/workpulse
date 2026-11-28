import 'package:material_ui/material_ui.dart';

import '../router/routes.dart';
import '../theme/app_theme.dart';

/// Stand-in for screens built in later tasks.
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage({super.key, required this.route, required this.task});

  final AppRoute route;
  final String task;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(route.icon, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 12),
          Text(route.label, style: AppText.pageTitle),
          const SizedBox(height: 6),
          Text('Built in task $task', style: AppText.small.copyWith(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}
