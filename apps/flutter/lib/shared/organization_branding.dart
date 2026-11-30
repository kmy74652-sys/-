import 'package:supabase_flutter/supabase_flutter.dart';

class OrganizationBranding {
  const OrganizationBranding({required this.name, required this.tagline, this.englishName = '', this.phone = '', this.email = '', this.address = '', this.logoUrl});
  final String name, tagline, englishName, phone, email, address;
  final String? logoUrl;
  static const fallback = OrganizationBranding(
    name: 'مؤسسة الشاعري للتجارة العامة',
    tagline: 'Smart Business Management',
    englishName: 'Al-Shaeri General Trading Establishment',
  );
}

class OrganizationBrandingStore {
  OrganizationBrandingStore._();
  static final instance = OrganizationBrandingStore._();
  OrganizationBranding? _cached;
  Future<OrganizationBranding> forSession() async {
    if (_cached != null) return _cached!;
    try {
      final raw = await Supabase.instance.client.rpc('mobile_my_profile');
      final employee = raw is Map ? raw['employee'] : null;
      final id = employee is Map ? (employee['institutionId'] ?? employee['organization_id']) : null;
      if (id != null && '$id'.isNotEmpty) {
        final row = await Supabase.instance.client.from('organizations').select('name,settings').eq('id', '$id').maybeSingle();
        final settings = row?['settings'] is Map ? Map<String, dynamic>.from(row!['settings'] as Map) : <String, dynamic>{};
        final branding = settings['branding'] is Map ? Map<String, dynamic>.from(settings['branding'] as Map) : <String, dynamic>{};
        _cached = OrganizationBranding(
          name: '${row?['name'] ?? branding['name'] ?? OrganizationBranding.fallback.name}',
          tagline: '${branding['tagline'] ?? OrganizationBranding.fallback.tagline}',
          englishName: '${branding['english_name'] ?? OrganizationBranding.fallback.englishName}',
          phone: '${branding['phone'] ?? ''}', email: '${branding['email'] ?? ''}',
          address: '${branding['address'] ?? ''}', logoUrl: branding['logo_url']?.toString(),
        );
        return _cached!;
      }
    } catch (_) {}
    return _cached = OrganizationBranding.fallback;
  }
  void invalidate() => _cached = null;
}
