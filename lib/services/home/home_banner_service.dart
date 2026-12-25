import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../config/app_environment.dart';
import '../http_client_service.dart';
import '../../utils/app_error_utils.dart';
import '../../models/home/home_banner_item.dart';

class HomeBannerService {
  HomeBannerService({http.Client? client})
    : _client = client ?? HttpClientService().client,
      _ownsClient = false;

  final http.Client _client;
  final bool _ownsClient;

  Future<HomeBannerFeed> fetchHomeBanners() async {
    final response = await _client.get(AppEnvironment.content('/home-banners'));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(
        AppErrorUtils.backendMessage(
          response.body,
          fallback: 'Unable to load home promotions.',
        ),
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      return const HomeBannerFeed(
        banners: <HomeBannerItem>[],
        showFallbackSocialBanner: true,
      );
    }
    final items = decoded['banners'];
    final showFallbackSocialBanner =
        decoded['showFallbackSocialBanner'] != false;
    if (items is! List) {
      return HomeBannerFeed(
        banners: const <HomeBannerItem>[],
        showFallbackSocialBanner: showFallbackSocialBanner,
      );
    }

    return HomeBannerFeed(
      banners: items
          .whereType<Map>()
          .map((item) => HomeBannerItem.fromJson(item.cast<String, dynamic>()))
          .where((item) => item.id.isNotEmpty)
          .toList(growable: false),
      showFallbackSocialBanner: showFallbackSocialBanner,
    );
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
