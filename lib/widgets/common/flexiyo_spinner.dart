import 'package:material_ui/material_ui.dart';

class FlexiyoSpinner extends StatelessWidget {
  const FlexiyoSpinner({
    super.key,
    this.size = 24,
    this.strokeWidth = 1.8,
    this.color,
  });

  final double size;
  final double strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final spinnerColor = color ??
        Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.65);
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: strokeWidth,
        color: spinnerColor,
      ),
    );
  }
}
