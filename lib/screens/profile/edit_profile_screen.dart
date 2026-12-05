import 'dart:async';

import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/image_cropper_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key, required this.profile});

  final UserProfile profile;

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late UserProfile _profile;
  late final TextEditingController _usernameCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _designationCtrl;
  late final TextEditingController _bioCtrl;
  late final TextEditingController _countryCtrl;

  final List<String> _pronouns = [];
  final List<_LinkControllers> _linkCtrls = [];
  final _picker = ImagePicker();

  Timer? _usernameDebounce;
  String? _usernameStatus;
  bool _usernameAvailable = true;
  bool _checkingUsername = false;
  bool _saving = false;
  bool _uploadingAvatar = false;
  bool _uploadingBanner = false;

  static const _presetPronouns = ['he', 'him', 'she', 'her', 'they', 'them'];
  static const _presetCountries = [
    'India',
    'United States',
    'United Kingdom',
    'Canada',
    'Germany',
    'Japan',
    'Australia',
    'Singapore',
  ];

  @override
  void initState() {
    super.initState();
    _profile = widget.profile;
    _usernameCtrl = TextEditingController(text: _profile.username);
    _nameCtrl = TextEditingController(text: _profile.name ?? '');
    _designationCtrl = TextEditingController(text: _profile.designation ?? '');
    _bioCtrl = TextEditingController(text: _profile.bioText ?? '');
    _countryCtrl = TextEditingController(text: _profile.originCountry ?? '');
    if (_profile.pronouns != null) {
      _pronouns.addAll(_profile.pronouns!);
    }
    if (_profile.bioLinks != null) {
      for (final link in _profile.bioLinks!) {
        _linkCtrls.add(
          _LinkControllers(
            label: TextEditingController(text: link.label),
            url: TextEditingController(text: link.url),
          ),
        );
      }
    }
    _usernameCtrl.addListener(_onUsernameChanged);
  }

  @override
  void dispose() {
    _usernameDebounce?.cancel();
    _usernameCtrl.removeListener(_onUsernameChanged);
    _usernameCtrl.dispose();
    _nameCtrl.dispose();
    _designationCtrl.dispose();
    _bioCtrl.dispose();
    _countryCtrl.dispose();
    for (final c in _linkCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _onUsernameChanged() {
    final handle = _usernameCtrl.text.trim();
    _usernameDebounce?.cancel();
    if (handle == _profile.username) {
      setState(() {
        _usernameAvailable = true;
        _usernameStatus = null;
        _checkingUsername = false;
      });
      return;
    }
    if (!RegExp(r'^[a-z0-9._]{3,24}$').hasMatch(handle)) {
      setState(() {
        _usernameAvailable = false;
        _usernameStatus = '3-24 lowercase letters, numbers, . or _';
        _checkingUsername = false;
      });
      return;
    }
    setState(() {
      _checkingUsername = true;
      _usernameStatus = null;
    });
    _usernameDebounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final res = await ref
            .read(apiServiceProvider)
            .checkProfileUsernameAvailable(
              handle,
              excludeProfileId: _profile.id,
            );
        if (!mounted || _usernameCtrl.text.trim() != handle) return;
        setState(() {
          _checkingUsername = false;
          _usernameAvailable = res['available'] == true;
          _usernameStatus = res['message'] as String?;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() => _checkingUsername = false);
      }
    });
  }

  Future<void> _pickAndUploadImage({required bool isAvatar}) async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    final rawBytes = await picked.readAsBytes();
    if (!mounted) return;

    final croppedWebp = await ImageCropperDialog.show(
      context,
      imageBytes: rawBytes,
      aspectRatio: isAvatar ? 1.0 : 3.0,
      title: isAvatar ? 'Crop Avatar (1:1)' : 'Crop Banner (3:1)',
      maxOutputWidth: isAvatar ? 512 : 1500,
    );
    if (croppedWebp == null || !mounted) return;

    setState(() {
      if (isAvatar) {
        _uploadingAvatar = true;
      } else {
        _uploadingBanner = true;
      }
    });

    try {
      final api = ref.read(apiServiceProvider);
      final updated = isAvatar
          ? await api.uploadProfileAvatar(_profile.id, croppedWebp)
          : await api.uploadProfileBanner(_profile.id, croppedWebp);
      if (!mounted) return;
      setState(() {
        _profile = updated;
      });
      ref.read(authProvider.notifier).updateCachedProfile(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isAvatar ? 'Avatar updated' : 'Banner updated'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _uploadingAvatar = false;
          _uploadingBanner = false;
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving || !_usernameAvailable || _checkingUsername) return;
    final links = <Map<String, String>>[];
    for (final c in _linkCtrls) {
      final label = c.label.text.trim();
      final url = c.url.text.trim();
      if (label.isEmpty && url.isEmpty) continue;
      if (label.isEmpty ||
          (!url.startsWith('https://') && !url.startsWith('http://'))) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Each link needs a label and http(s):// URL'),
          ),
        );
        return;
      }
      links.add({'label': label, 'url': url});
    }

    setState(() => _saving = true);
    try {
      final updated = await ref.read(apiServiceProvider).updateProfile(
        _profile.id,
        {
          'username': _usernameCtrl.text.trim(),
          'name': _nameCtrl.text.trim().isEmpty ? null : _nameCtrl.text.trim(),
          'pronouns': _pronouns.isEmpty ? null : _pronouns,
          'designation': _designationCtrl.text.trim().isEmpty
              ? null
              : _designationCtrl.text.trim(),
          'bio_text':
              _bioCtrl.text.trim().isEmpty ? null : _bioCtrl.text.trim(),
          'bio_links': links.isEmpty ? null : links,
          'origin_country': _countryCtrl.text.trim().isEmpty
              ? null
              : _countryCtrl.text.trim(),
        },
      );
      ref.read(authProvider.notifier).updateCachedProfile(updated);
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A1017),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1017),
        title: const Text('Edit Profile'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed:
                  _saving || !_usernameAvailable || _checkingUsername ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SizedBox(
                height: 130,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_profile.bannerUrl != null &&
                          _profile.bannerUrl!.isNotEmpty)
                        Image.network(
                          _profile.bannerUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const BannerNetworkFallback(),
                        )
                      else
                        const BannerNetworkFallback(),
                      Container(color: Colors.black38),
                      Center(
                        child: OutlinedButton.icon(
                          onPressed: _uploadingBanner
                              ? null
                              : () => _pickAndUploadImage(isAvatar: false),
                          icon: _uploadingBanner
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.photo_camera, size: 18),
                          label: const Text('Change Banner (3:1)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white54),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  ProfileAvatarImage(
                    username: _profile.username,
                    avatarUrl: _profile.avatarUrl,
                    radius: 36,
                  ),
                  const SizedBox(width: 16),
                  OutlinedButton.icon(
                    onPressed: _uploadingAvatar
                        ? null
                        : () => _pickAndUploadImage(isAvatar: true),
                    icon: _uploadingAvatar
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.face_retouching_natural, size: 18),
                    label: const Text('Change Avatar (1:1)'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _usernameCtrl,
                decoration: InputDecoration(
                  labelText: 'Username',
                  prefixText: '@',
                  helperText: _checkingUsername
                      ? 'Checking availability...'
                      : (_usernameAvailable ? _usernameStatus : null),
                  errorText: _usernameAvailable ? null : _usernameStatus,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _designationCtrl,
                decoration: const InputDecoration(labelText: 'Designation'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _bioCtrl,
                maxLines: 3,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Bio'),
              ),
              const SizedBox(height: 12),
              const Text(
                'Pronouns',
                style: TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: _presetPronouns.map((p) {
                  final selected = _pronouns.contains(p);
                  return FilterChip(
                    label: Text(p),
                    selected: selected,
                    onSelected: (val) {
                      setState(() {
                        if (val && _pronouns.length < 5) {
                          _pronouns.add(p);
                        } else {
                          _pronouns.remove(p);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _presetCountries.contains(_countryCtrl.text)
                    ? _countryCtrl.text
                    : null,
                decoration: const InputDecoration(labelText: 'Origin Country'),
                items: [
                  const DropdownMenuItem<String>(
                    value: '',
                    child: Text('None'),
                  ),
                  ..._presetCountries.map(
                    (c) => DropdownMenuItem(value: c, child: Text(c)),
                  ),
                ],
                onChanged: (val) {
                  setState(() => _countryCtrl.text = val ?? '');
                },
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  const Text(
                    'Bio Links',
                    style: TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _linkCtrls.length >= 5
                        ? null
                        : () {
                            setState(() {
                              _linkCtrls.add(
                                _LinkControllers(
                                  label: TextEditingController(),
                                  url: TextEditingController(),
                                ),
                              );
                            });
                          },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Link'),
                  ),
                ],
              ),
              ..._linkCtrls.asMap().entries.map((entry) {
                final i = entry.key;
                final c = entry.value;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: c.label,
                          decoration: const InputDecoration(labelText: 'Label'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: c.url,
                          decoration: const InputDecoration(
                            labelText: 'URL',
                            hintText: 'https://...',
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        onPressed: () {
                          setState(() {
                            _linkCtrls.removeAt(i).dispose();
                          });
                        },
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkControllers {
  _LinkControllers({required this.label, required this.url});
  final TextEditingController label;
  final TextEditingController url;

  void dispose() {
    label.dispose();
    url.dispose();
  }
}
