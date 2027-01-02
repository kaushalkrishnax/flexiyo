import 'package:material_ui/material_ui.dart';

class FlexiyoGap extends StatelessWidget {
  const FlexiyoGap.v(double size, {super.key})
      : width = null,
        height = size;

  const FlexiyoGap.h(double size, {super.key})
      : width = size,
        height = null;

  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: width, height: height);
  }
}
