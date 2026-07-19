import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/snack.dart';
import '../../shared/engine_service.dart';

/// Real login against Platzi's auth API. The demo account is public and
/// documented by Platzi.
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _email = TextEditingController(text: 'john@mail.com');
  final _password = TextEditingController(text: 'changeme');
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final bundle = ref.read(engineServiceProvider).valueOrNull;
    if (bundle == null) return;
    setState(() => _busy = true);
    final error =
        await bundle.auth.login(_email.text.trim(), _password.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      Snack.error(context, error);
      return;
    }
    Snack.success(context, 'Logged in — tokens stored in memory only');
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Login (Platzi)')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Authenticates against Platzi Fake Store\'s real auth API. '
            'Tokens are injected into requests at execute time — never '
            'persisted into queued jobs (see the package README, Security).',
            style: TextStyle(fontSize: 12.5, color: Colors.black54),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
                labelText: 'Email', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(
                labelText: 'Password', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _busy ? null : _login,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Login'),
          ),
          const SizedBox(height: 10),
          const Text('Demo account: john@mail.com / changeme',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.black45)),
        ],
      ),
    );
  }
}