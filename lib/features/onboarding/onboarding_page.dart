import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/db/database_provider.dart';
import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import '../settings/logo_pick.dart';

const _kWalkthroughDone = 'envoice_walkthrough_done_v1';

/// True when the shop has a real business name on file.
Future<bool> isBusinessSetupComplete(AppDatabase db) async {
  final p = await db.getBusinessProfile();
  if (p == null) return false;
  return p.companyName.trim().isNotEmpty &&
      p.companyName.trim().toLowerCase() != 'my business';
}

Future<bool> isWalkthroughDone() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_kWalkthroughDone) ?? false;
}

Future<void> markWalkthroughDone() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_kWalkthroughDone, true);
}

/// First-run gate: business details, then a 3-card walkthrough.
class OnboardingPage extends ConsumerStatefulWidget {
  final VoidCallback onFinished;

  const OnboardingPage({super.key, required this.onFinished});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final _page = PageController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  int _index = 0;
  bool _saving = false;
  String? _logoPath;

  static const _tips = [
    (
      Icons.receipt_long_rounded,
      'Create invoices offline',
      'Add a client, line items, and amounts with no internet. Preview and share when you are ready.',
    ),
    (
      Icons.picture_as_pdf_outlined,
      'Professional PDFs',
      'Naira and names with accents render correctly. Payment details print on unpaid invoices.',
    ),
    (
      Icons.bar_chart_rounded,
      'See what is owed',
      'Open Reports from the Invoices tab to filter paid vs unpaid and totals by customer or item.',
    ),
  ];

  @override
  void dispose() {
    _page.dispose();
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _saveBusiness() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your business name to continue')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final db = ref.read(databaseProvider);
      await db.upsertBusinessProfile(BusinessProfilesCompanion(
        companyName: Value(name),
        phone: Value(_phone.text.trim().isEmpty ? null : _phone.text.trim()),
        email: Value(_email.text.trim().isEmpty ? null : _email.text.trim()),
        logoPath: Value(_logoPath),
        updatedAt: Value(DateTime.now()),
      ));
      HapticFeedback.mediumImpact();
      await _page.nextPage(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _finish() async {
    await markWalkthroughDone();
    HapticFeedback.mediumImpact();
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
              child: Row(
                children: List.generate(4, (i) {
                  final on = i <= _index;
                  return Expanded(
                    child: Container(
                      height: 3,
                      margin: EdgeInsets.only(right: i < 3 ? 6 : 0),
                      decoration: BoxDecoration(
                        color: on ? AppColors.black : AppColors.fill,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  );
                }),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _page,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _index = i),
                children: [
                  _businessStep(),
                  for (var t = 0; t < _tips.length; t++) _tipStep(t),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _businessStep() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      children: [
        Text('Your business', style: Theme.of(context).textTheme.displayLarge),
        const SizedBox(height: 8),
        Text(
          'This appears on every invoice. You can change it later in Settings.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.secondary,
                height: 1.4,
              ),
        ),
        const SizedBox(height: 28),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Business name',
            hintText: 'e.g. Ada Cleaning Co.',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Phone (optional)',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Email (optional)',
          ),
        ),
        const SizedBox(height: 20),
        Text('Logo (optional)', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Text(
          'Shows on invoices and receipts. You can change it later in Settings.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppColors.secondary,
              ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (_logoPath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(_logoPath!),
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                ),
              )
            else
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.fill,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.storefront_outlined),
              ),
            const SizedBox(width: 12),
            TextButton(
              onPressed: () async {
                final path = await pickAndStoreLogo(previousPath: _logoPath);
                if (path != null) setState(() => _logoPath = path);
              },
              child: Text(_logoPath == null ? 'Add logo' : 'Change logo'),
            ),
          ],
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton(
            onPressed: _saving ? null : _saveBusiness,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.black,
              foregroundColor: AppColors.white,
            ),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Continue'),
          ),
        ),
      ],
    );
  }

  Widget _tipStep(int t) {
    final tip = _tips[t];
    final last = t == _tips.length - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(tip.$1, size: 40, color: AppColors.black),
          const SizedBox(height: 20),
          Text(tip.$2, style: Theme.of(context).textTheme.displayLarge),
          const SizedBox(height: 12),
          Text(
            tip.$3,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.secondary,
                  height: 1.45,
                ),
          ),
          const Spacer(),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: last
                  ? _finish
                  : () {
                      HapticFeedback.selectionClick();
                      _page.nextPage(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOut,
                      );
                    },
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.black,
                foregroundColor: AppColors.white,
              ),
              child: Text(last ? 'Start invoicing' : 'Next'),
            ),
          ),
        ],
      ),
    );
  }
}
