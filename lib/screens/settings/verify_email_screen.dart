import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/widgets/auth/auth_background.dart';
import 'package:flexiyo/widgets/auth/email_verification_form.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';

class VerifyEmailScreen extends ConsumerWidget {
  const VerifyEmailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final hasEmail = (user?.email?.trim().isNotEmpty ?? false);
    final isVerified = hasEmail && (user?.emailVerified ?? false);
    final appBarTitle = isVerified
        ? 'Change Email'
        : hasEmail
            ? 'Verify Email'
            : 'Add Email';

    return AuthBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text(appBarTitle),
          leading: IconButton(
            icon: const HugeIcon(icon: HugeIcons.strokeRoundedArrowLeft02),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/settings');
              }
            },
            tooltip: 'Back',
          ),
        ),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: EmailVerificationForm(
                  username:
                      ref.watch(authProvider).activeProfile?.username ?? '',
                  initialEmail: user?.email,
                  isEmailVerified: user?.emailVerified ?? false,
                  onVerified: () {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Email verified!'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/settings');
                    }
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
