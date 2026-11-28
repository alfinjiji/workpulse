import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

IconData containerRoleIcon(ContainerRole r) => switch (r) {
  ContainerRole.app => Icons.code,
  ContainerRole.web => Icons.public,
  ContainerRole.database => Icons.storage,
  ContainerRole.cache => Icons.bolt,
  ContainerRole.node => Icons.hexagon_outlined,
  ContainerRole.worker => Icons.work_history_outlined,
  ContainerRole.other => Icons.inventory_2_outlined,
};
