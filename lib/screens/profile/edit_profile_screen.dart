import 'dart:async';

import 'package:flexiyo/core/theme.dart';
import 'package:flexiyo/models/user_profile.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/profile_media_cache.dart';
import 'package:flexiyo/services/media/network_media_cache.dart';
import 'package:flexiyo/widgets/app_popup.dart';
import 'package:flexiyo/widgets/media/cached_network_image.dart';
import 'package:flexiyo/widgets/profile/banner_network_painter.dart';
import 'package:flexiyo/widgets/profile/image_cropper_dialog.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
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
  late final TextEditingController _workCtrl;
  late final TextEditingController _bioCtrl;
  late final TextEditingController _basedInCtrl;
  final FocusNode _basedInFocus = FocusNode();
  bool _showCountryDropdown = false;

  final List<String> _pronouns = [];
  final List<_LinkControllers> _linkCtrls = [];
  final _picker = ImagePicker();

  Timer? _usernameDebounce;
  String? _usernameStatus;
  bool _usernameAvailable = true;
  bool _checkingUsername = false;
  bool _saving = false;
  bool _uploadingAvatar = false;
  bool _removingAvatar = false;
  bool _uploadingBanner = false;
  bool _removingBanner = false;

  static const _presetPronouns = ['he', 'him', 'she', 'her', 'they', 'them'];

  static const List<String> _allCountries = [
    'Afghanistan',
    'Albania',
    'Algeria',
    'Andorra',
    'Angola',
    'Antigua and Barbuda',
    'Argentina',
    'Armenia',
    'Australia',
    'Austria',
    'Azerbaijan',
    'Bahamas',
    'Bahrain',
    'Bangladesh',
    'Barbados',
    'Belarus',
    'Belgium',
    'Belize',
    'Benin',
    'Bhutan',
    'Bolivia',
    'Bosnia and Herzegovina',
    'Botswana',
    'Brazil',
    'Brunei',
    'Bulgaria',
    'Burkina Faso',
    'Burundi',
    'Cabo Verde',
    'Cambodia',
    'Cameroon',
    'Canada',
    'Central African Republic',
    'Chad',
    'Chile',
    'China',
    'Colombia',
    'Comoros',
    'Congo',
    'Costa Rica',
    'Croatia',
    'Cuba',
    'Cyprus',
    'Czechia',
    'Democratic Republic of the Congo',
    'Denmark',
    'Djibouti',
    'Dominica',
    'Dominican Republic',
    'Ecuador',
    'Egypt',
    'El Salvador',
    'Equatorial Guinea',
    'Eritrea',
    'Estonia',
    'Eswatini',
    'Ethiopia',
    'Fiji',
    'Finland',
    'France',
    'Gabon',
    'Gambia',
    'Georgia',
    'Germany',
    'Ghana',
    'Greece',
    'Grenada',
    'Guatemala',
    'Guinea',
    'Guinea-Bissau',
    'Guyana',
    'Haiti',
    'Honduras',
    'Hungary',
    'Iceland',
    'India',
    'Indonesia',
    'Iran',
    'Iraq',
    'Ireland',
    'Israel',
    'Italy',
    'Jamaica',
    'Japan',
    'Jordan',
    'Kazakhstan',
    'Kenya',
    'Kiribati',
    'Kuwait',
    'Kyrgyzstan',
    'Laos',
    'Latvia',
    'Lebanon',
    'Lesotho',
    'Liberia',
    'Libya',
    'Liechtenstein',
    'Lithuania',
    'Luxembourg',
    'Madagascar',
    'Malawi',
    'Malaysia',
    'Maldives',
    'Mali',
    'Malta',
    'Marshall Islands',
    'Mauritania',
    'Mauritius',
    'Mexico',
    'Micronesia',
    'Moldova',
    'Monaco',
    'Mongolia',
    'Montenegro',
    'Morocco',
    'Mozambique',
    'Myanmar',
    'Namibia',
    'Nauru',
    'Nepal',
    'Netherlands',
    'New Zealand',
    'Nicaragua',
    'Niger',
    'Nigeria',
    'North Korea',
    'North Macedonia',
    'Norway',
    'Oman',
    'Pakistan',
    'Palau',
    'Palestine',
    'Panama',
    'Papua New Guinea',
    'Paraguay',
    'Peru',
    'Philippines',
    'Poland',
    'Portugal',
    'Qatar',
    'Romania',
    'Russia',
    'Rwanda',
    'Saint Kitts and Nevis',
    'Saint Lucia',
    'Saint Vincent and the Grenadines',
    'Samoa',
    'San Marino',
    'Sao Tome and Principe',
    'Saudi Arabia',
    'Senegal',
    'Serbia',
    'Seychelles',
    'Sierra Leone',
    'Singapore',
    'Slovakia',
    'Slovenia',
    'Solomon Islands',
    'Somalia',
    'South Africa',
    'South Korea',
    'South Sudan',
    'Spain',
    'Sri Lanka',
    'Sudan',
    'Suriname',
    'Sweden',
    'Switzerland',
    'Syria',
    'Taiwan',
    'Tajikistan',
    'Tanzania',
    'Thailand',
    'Timor-Leste',
    'Togo',
    'Tonga',
    'Trinidad and Tobago',
    'Tunisia',
    'Turkey',
    'Turkmenistan',
    'Tuvalu',
    'Uganda',
    'Ukraine',
    'United Arab Emirates',
    'United Kingdom',
    'United States',
    'Uruguay',
    'Uzbekistan',
    'Vanuatu',
    'Vatican City',
    'Venezuela',
    'Vietnam',
    'Yemen',
    'Zambia',
    'Zimbabwe',
  ];

  List<String> get _filteredCountries {
    final query = _basedInCtrl.text.trim().toLowerCase();
    if (query.isEmpty) return _allCountries;
    return _allCountries
        .where((c) => c.toLowerCase().startsWith(query))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _profile = widget.profile;
    _usernameCtrl = TextEditingController(text: _profile.username);
    _nameCtrl = TextEditingController(text: _profile.name ?? '');
    _workCtrl = TextEditingController(text: _profile.bioWork ?? '');
    _bioCtrl = TextEditingController(text: _profile.bioText ?? '');
    _basedInCtrl = TextEditingController(text: _profile.basedIn ?? '');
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
    _basedInFocus.addListener(() {
      if (mounted) {
        setState(() => _showCountryDropdown = _basedInFocus.hasFocus);
      }
    });
  }

  @override
  void dispose() {
    _usernameDebounce?.cancel();
    _usernameCtrl.removeListener(_onUsernameChanged);
    _usernameCtrl.dispose();
    _nameCtrl.dispose();
    _workCtrl.dispose();
    _bioCtrl.dispose();
    _basedInCtrl.dispose();
    _basedInFocus.dispose();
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
        final res =
            await ref.read(apiServiceProvider).checkProfileUsernameAvailable(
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

  Future<void> _removeProfileImage({required bool isAvatar}) async {
    final imageUrl = isAvatar ? _profile.avatarUrl : _profile.bannerUrl;
    if (imageUrl == null || imageUrl.isEmpty) return;

    final confirmed = await showAppPopup<bool>(
      context: context,
      maxWidth: 400,
      builder: (ctx) => AppPopup(
        title: isAvatar ? 'Remove profile picture?' : 'Remove banner?',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Text(
            isAvatar
                ? 'Your profile picture will be replaced with the default avatar.'
                : 'Your profile banner will be removed.',
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      if (isAvatar) {
        _removingAvatar = true;
      } else {
        _removingBanner = true;
      }
    });

    try {
      final api = ref.read(apiServiceProvider);
      final updated = isAvatar
          ? await api.deleteProfileAvatar(_profile.id)
          : await api.deleteProfileBanner(_profile.id);
      await ProfileMediaCacheManager.evictUrl(imageUrl);
      if (!mounted) return;
      setState(() => _profile = updated);
      ref.read(authProvider.notifier).updateCachedProfile(updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(isAvatar ? 'Profile picture removed' : 'Banner removed'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removal failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          if (isAvatar) {
            _removingAvatar = false;
          } else {
            _removingBanner = false;
          }
        });
      }
    }
  }

  bool get _hasUnsavedChanges {
    if (_usernameCtrl.text.trim() != widget.profile.username) return true;
    if (_nameCtrl.text.trim() != (widget.profile.name ?? '')) return true;
    if (_workCtrl.text.trim() != (widget.profile.bioWork ?? '')) return true;
    if (_bioCtrl.text.trim() != (widget.profile.bioText ?? '')) return true;
    if (_basedInCtrl.text.trim() != (widget.profile.basedIn ?? '')) return true;

    final originalPronouns = widget.profile.pronouns ?? const <String>[];
    if (_pronouns.length != originalPronouns.length ||
        !_pronouns.toSet().containsAll(originalPronouns)) {
      return true;
    }

    final originalLinks = widget.profile.bioLinks ?? const <BioLink>[];
    final draftLinks = <BioLink>[];
    for (final c in _linkCtrls) {
      final label = c.label.text.trim();
      final url = c.url.text.trim();
      if (label.isEmpty && url.isEmpty) continue;
      draftLinks.add(BioLink(label: label, url: url));
    }
    if (draftLinks.length != originalLinks.length) return true;
    for (var i = 0; i < draftLinks.length; i++) {
      if (draftLinks[i].label != originalLinks[i].label ||
          draftLinks[i].url != originalLinks[i].url) {
        return true;
      }
    }
    return false;
  }

  bool get _canSave => !_saving && _usernameAvailable && !_checkingUsername;

  Future<void> _confirmDiscardOrSave() async {
    final discard = await showAppPopup<bool>(
      context: context,
      maxWidth: 400,
      builder: (ctx) => AppPopup(
        title: 'Discard changes?',
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
          FilledButton(
            onPressed: _canSave
                ? () {
                    Navigator.of(ctx).pop(false);
                    _save();
                  }
                : null,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Save'),
          ),
        ],
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: FlexiyoSpacing.s20),
          child: Text(
            'You have unsaved changes to your profile. Discard them?',
          ),
        ),
      ),
    );
    if (discard == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _save() async {
    if (!_canSave) return;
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
          'bio_work':
              _workCtrl.text.trim().isEmpty ? null : _workCtrl.text.trim(),
          'bio_text':
              _bioCtrl.text.trim().isEmpty ? null : _bioCtrl.text.trim(),
          'bio_links': links.isEmpty ? null : links,
          'based_in': _basedInCtrl.text.trim().isEmpty
              ? null
              : _basedInCtrl.text.trim(),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filtered = _filteredCountries;

    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscardOrSave();
      },
      child: Scaffold(
        backgroundColor: isDark ? const Color(0xFF0A1017) : null,
        appBar: AppBar(
          backgroundColor: isDark ? const Color(0xFF0A1017) : null,
          title: const Text('Edit Profile'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: _canSave ? _save : null,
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
                          CachedNetworkImageView(
                            url: _profile.bannerUrl!,
                            fit: BoxFit.cover,
                            ttl: NetworkMediaCache.profileTtl,
                            refreshOnManualReload: true,
                            placeholder: const BannerNetworkFallback(),
                            errorWidget: const BannerNetworkFallback(),
                          )
                        else
                          const BannerNetworkFallback(),
                        Container(color: Colors.black38),
                        if (_profile.bannerUrl != null &&
                            _profile.bannerUrl!.isNotEmpty)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                tooltip: 'Remove banner',
                                onPressed: (_uploadingBanner || _removingBanner)
                                    ? null
                                    : () => _removeProfileImage(
                                          isAvatar: false,
                                        ),
                                icon: _removingBanner
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const HugeIcon(
                                        icon: HugeIcons.strokeRoundedDelete02,
                                        size: 18,
                                        color: Colors.redAccent,
                                      ),
                              ),
                            ),
                          ),
                        Center(
                          child: OutlinedButton.icon(
                            onPressed: (_uploadingBanner || _removingBanner)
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
                    SizedBox(
                      width: 76,
                      height: 76,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ProfileAvatarImage(
                            username: _profile.username,
                            avatarUrl: _profile.avatarUrl,
                            radius: 36,
                          ),
                          if (_profile.avatarUrl != null &&
                              _profile.avatarUrl!.isNotEmpty)
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: Material(
                                color: Theme.of(context).colorScheme.surface,
                                shape: const CircleBorder(),
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: (_uploadingAvatar || _removingAvatar)
                                      ? null
                                      : () => _removeProfileImage(
                                            isAvatar: true,
                                          ),
                                  child: Tooltip(
                                    message: 'Remove profile picture',
                                    child: SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: Center(
                                        child: _removingAvatar
                                            ? const SizedBox(
                                                width: 12,
                                                height: 12,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const HugeIcon(
                                                icon: HugeIcons
                                                    .strokeRoundedDelete02,
                                                size: 13,
                                                color: Colors.redAccent,
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    OutlinedButton.icon(
                      onPressed: (_uploadingAvatar || _removingAvatar)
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
                  controller: _workCtrl,
                  decoration: const InputDecoration(labelText: 'Work'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _bioCtrl,
                  maxLines: 3,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'Bio'),
                ),
                const SizedBox(height: 12),
                Text(
                  'Pronouns',
                  style: TextStyle(
                    color: isDark ? Colors.white70 : Colors.black87,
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
                TextField(
                  controller: _basedInCtrl,
                  focusNode: _basedInFocus,
                  onChanged: (_) => setState(() => _showCountryDropdown = true),
                  decoration: InputDecoration(
                    labelText: 'Based In',
                    hintText: 'Search country...',
                    suffixIcon: _basedInCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              setState(() {
                                _basedInCtrl.clear();
                                _showCountryDropdown = true;
                              });
                            },
                          )
                        : const Icon(Icons.search, size: 18),
                  ),
                ),
                if (_showCountryDropdown && filtered.isNotEmpty)
                  Container(
                    height: 200,
                    margin: const EdgeInsets.only(top: 6),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF171A1F)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white12 : Colors.black12,
                      ),
                    ),
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemExtent: 44,
                      itemBuilder: (context, index) {
                        final country = filtered[index];
                        return InkWell(
                          onTap: () {
                            setState(() {
                              _basedInCtrl.text = country;
                              _showCountryDropdown = false;
                            });
                            _basedInFocus.unfocus();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                country,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text(
                      'Bio Links',
                      style: TextStyle(
                        color: isDark ? Colors.white70 : Colors.black87,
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
                            decoration:
                                const InputDecoration(labelText: 'Label'),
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
                          icon: const HugeIcon(
                            icon: HugeIcons.strokeRoundedDelete02,
                            size: 18,
                            color: Colors.redAccent,
                          ),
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
