import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/providers/app_theme_provider.dart';
import 'package:flexiyo/widgets/common/flexiyo_top_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

class AppThemeScreen extends ConsumerWidget {
  const AppThemeScreen({super.key});

  static List<AppThemePreset> _orderedGridPresets() {
    const presets = AppThemePreset.all;
    const rows = 5;
    final ordered = <AppThemePreset>[];
    for (var row = 0; row < rows; row++) {
      ordered.add(presets[row]);
      ordered.add(presets[row + rows]);
    }
    return ordered;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(appThemePresetProvider);
    final gridPresets = _orderedGridPresets();

    return Scaffold(
      appBar: const FlexiyoAppBar(
        title: 'App Theme',
        fallbackRoute: '/settings',
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(FlexiyoSpacing.s16),
          child: Column(
            children: [
              for (var row = 0; row < 5; row++) ...[
                if (row > 0) const SizedBox(height: FlexiyoSpacing.s12),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _ThemePresetCard(
                          preset: gridPresets[row * 2],
                          isSelected: selected.id == gridPresets[row * 2].id,
                          onTap: () => ref
                              .read(appThemePresetProvider.notifier)
                              .selectPreset(gridPresets[row * 2]),
                        ),
                      ),
                      const SizedBox(width: FlexiyoSpacing.s12),
                      Expanded(
                        child: _ThemePresetCard(
                          preset: gridPresets[row * 2 + 1],
                          isSelected:
                              selected.id == gridPresets[row * 2 + 1].id,
                          onTap: () => ref
                              .read(appThemePresetProvider.notifier)
                              .selectPreset(gridPresets[row * 2 + 1]),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePresetCard extends StatelessWidget {
  const _ThemePresetCard({
    required this.preset,
    required this.isSelected,
    required this.onTap,
  });

  final AppThemePreset preset;
  final bool isSelected;
  final VoidCallback onTap;

  TextStyle _previewTitleStyle(TextStyle? base) {
    final style = base ?? const TextStyle(fontSize: 14);
    final weighted = style.copyWith(fontWeight: FontWeight.w700);
    return switch (preset.fontFamily) {
      'Space Grotesk' => GoogleFonts.spaceGrotesk(textStyle: weighted),
      'Outfit' => GoogleFonts.outfit(textStyle: weighted),
      'Chakra Petch' => GoogleFonts.chakraPetch(textStyle: weighted),
      'Pixelify Sans' => GoogleFonts.pixelifySans(textStyle: weighted),
      'Quicksand' => GoogleFonts.quicksand(textStyle: weighted),
      'DM Sans' => GoogleFonts.dmSans(textStyle: weighted),
      'Nunito' => GoogleFonts.nunito(textStyle: weighted),
      'Lora' => GoogleFonts.lora(textStyle: weighted),
      'JetBrains Mono' => GoogleFonts.jetBrainsMono(textStyle: weighted),
      _ => GoogleFonts.plusJakartaSans(textStyle: weighted),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeBorderColor = isDark ? preset.darkAccent : preset.accent;
    final checkFg = isDark ? preset.darkOnAccent : preset.lightOnAccent;

    return Material(
      color: colorScheme.surface,
      borderRadius: BorderRadius.circular(FlexiyoRadius.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FlexiyoRadius.md),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FlexiyoRadius.md),
            border: Border.all(
              color: isSelected ? activeBorderColor : colorScheme.outlineVariant,
              width: isSelected ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 112,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [preset.gradientStart, preset.gradientEnd],
                  ),
                ),
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 60,
                        height: 60,
                        child: SvgPicture.asset(
                          preset.iconAsset,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    if (isSelected)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: activeBorderColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: checkFg,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(FlexiyoSpacing.s12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _previewTitleStyle(
                        Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(height: FlexiyoSpacing.s4),
                    Text(
                      preset.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
