/// Inventory settings: the mock backend for the INV-SET rows. Routes this unit owns
/// (the only file that registers them):
///
/// - GET /inventory/orgs/{org_id}/settings (getInventorySettings)
/// - PUT /inventory/orgs/{org_id}/settings (updateInventorySettings)
/// - POST /inventory/orgs/{org_id}/categories (createIngredientCategory) — also used by Ingredients' "New category…"
/// - PATCH /inventory/orgs/{org_id}/categories/{id} (updateIngredientCategory)
/// - DELETE /inventory/orgs/{org_id}/categories/{id} (deleteIngredientCategory)
///
/// The categories list is a shared read. Gates, words and checks are the
/// backend's (`MadarRust src/inventory/handlers.rs`): read = inventory.read,
/// create = inventory.items.create, update = inventory.adjust,
/// delete = inventory.items.delete.
library;

import 'package:dashboard_api/mock.dart';

import '../area_seed.dart';
import 'ingredients_mock.dart' show ingredientCategorySlug;
import 'inventory_views.dart';

void registerInvSettingsMocks(MockServer server, MockDb db) {
  final cats = db[InvTables.categories];

  String org(MockRequest req) {
    final id = req.param('org_id');
    req.requireSameOrg(id);
    return id;
  }

  /// The backend's 1–80 character name rule.
  String checkedName(MockRequest req, Object? raw) {
    final name = ((raw as String?) ?? '').trim();
    if (name.isEmpty || name.runes.length > 80) {
      req.badRequest('Category name must be 1–80 characters');
    }
    return name;
  }

  MockRow category(MockRequest req, String orgId) {
    final c = cats.find(req.param('id'));
    if (c == null || c['org_id'] != orgId) req.notFound('Category not found');
    return c;
  }

  MockRow view(MockRow c) => {
    ...c,
    'ingredient_count': db[InvTables.ingredients]
        .where((i) => i['category_id'] == c['id'])
        .length,
  };

  /// The transfer switches the settings row holds (Release D); the defaults
  /// are today's behaviour.
  Map<String, Object?> transferFields(String orgId) {
    final r = db[InvTables.settings].find(orgId);
    final marks = (r?['location_markups'] as Map?)?.cast<String, Object?>();
    return {
      'transfer_rule': r?['transfer_rule'] ?? 'open',
      'transfer_approve_over': r?['transfer_approve_over'],
      'transfer_partial_receive': r?['transfer_partial_receive'] ?? false,
      'transfer_difference_review': r?['transfer_difference_review'] ?? false,
      'transfer_pricing': r?['transfer_pricing'] ?? 'cost',
      'transfer_markup_bp': r?['transfer_markup_bp'] ?? 0,
      'transfer_overdue_hours': r?['transfer_overdue_hours'] ?? 24,
      'transfer_location_markups': [
        for (final b in db['branches'].where(
          (b) => b['org_id'] == orgId && b['is_active'] != false,
        ))
          {
            'branch_id': b['id'],
            'branch_name': b['name'],
            'kind': b['kind'] ?? 'branch',
            'markup_bp': marks?[b['id']],
          },
      ],
    };
  }

  server.on('GET', '/inventory/orgs/{org_id}/settings', (req) {
    req.requireCap('inventory.read');
    final orgId = org(req);
    return MockResponse.ok({
      'stocktake_variance_threshold_pct': InvViews.thresholdPct(db, orgId),
      ...transferFields(orgId),
    });
  });

  // The company's stock rules are the owner's (`stock.rules.edit`).
  server.on('PUT', '/inventory/orgs/{org_id}/settings', (req) {
    final orgId = org(req);
    if (!req.persona.isOwner) {
      req.fail(
        MockResponse.error(
          403,
          "Only the owner changes the company's stock rules.",
          code: 'OWNER_ONLY',
        ),
      );
    }
    final b = req.json;
    final pct = b['stocktake_variance_threshold_pct'];
    if (pct is! num || pct < 0 || pct > 100) {
      req.badRequest(
        'stocktake_variance_threshold_pct must be between 0 and 100',
      );
    }
    final was = db[InvTables.settings].find(orgId);
    final row = <String, Object?>{
      ...?was,
      'id': orgId,
      'org_id': orgId,
      'stocktake_variance_threshold_pct': pct.toDouble(),
    };
    // Each transfer field is optional (absent = unchanged); the approval
    // limit says null out loud to clear it.
    for (final k in const [
      'transfer_rule',
      'transfer_partial_receive',
      'transfer_difference_review',
      'transfer_pricing',
      'transfer_markup_bp',
      'transfer_overdue_hours',
    ]) {
      if (b[k] != null) row[k] = b[k];
    }
    if (b.containsKey('transfer_approve_over')) {
      final v = b['transfer_approve_over'];
      if (v != null && (v is! num || v <= 0)) {
        req.badRequest('transfer_approve_over must be greater than 0');
      }
      row['transfer_approve_over'] = v;
    }
    final markupBp = row['transfer_markup_bp'];
    if (markupBp is num && (markupBp < 0 || markupBp > 50000)) {
      req.badRequest('transfer_markup_bp must be between 0 and 50000');
    }
    final overdue = row['transfer_overdue_hours'];
    if (overdue is num && (overdue < 1 || overdue > 720)) {
      req.badRequest('transfer_overdue_hours must be between 1 and 720');
    }
    if (b['transfer_location_markups'] case final List list) {
      final marks = {
        ...?(row['location_markups'] as Map?)?.cast<String, Object?>(),
      };
      for (final m in list.cast<Map>()) {
        marks['${m['branch_id']}'] = m['markup_bp'];
      }
      row['location_markups'] = marks;
    }
    db[InvTables.settings].put(row);
    return MockResponse.ok({
      'stocktake_variance_threshold_pct': pct,
      ...transferFields(orgId),
    });
  });

  server.on('POST', '/inventory/orgs/{org_id}/categories', (req) {
    req.requireCap('inventory.items.create');
    final orgId = org(req);
    final b = req.json;
    final name = checkedName(req, b['name']);
    final given = (b['slug'] as String?)?.trim() ?? '';
    final String slug;
    if (given.isNotEmpty) {
      if (!RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(given)) {
        req.badRequest('slug may only contain a-z, 0-9 and _ (max 64)');
      }
      slug = given;
    } else {
      slug =
          ingredientCategorySlug(name) ??
          req.badRequest('Category name must contain a letter or digit');
    }
    if (cats.firstWhere((c) => c['org_id'] == orgId && c['slug'] == slug) !=
        null) {
      req.conflict("A category with the key '$slug' already exists");
    }
    final row = cats.insert({
      'org_id': orgId,
      'slug': slug,
      'name': name,
      'sort_order': (b['sort_order'] as num?)?.toInt() ?? 10,
      'is_packaging': b['is_packaging'] ?? slug == 'packaging',
    });
    return MockResponse.created(view(row));
  });

  server.on('PATCH', '/inventory/orgs/{org_id}/categories/{id}', (req) {
    req.requireCap('inventory.adjust');
    final orgId = org(req);
    final b = req.json;
    final c = category(req, orgId);
    final row = cats.update(c['id']! as String, {
      if (b['name'] != null) 'name': checkedName(req, b['name']),
      if (b['sort_order'] is num)
        'sort_order': (b['sort_order']! as num).toInt(),
      if (b['is_packaging'] is bool) 'is_packaging': b['is_packaging'],
    });
    return MockResponse.ok(view(row));
  });

  server.on('DELETE', '/inventory/orgs/{org_id}/categories/{id}', (req) {
    req.requireCap('inventory.items.delete');
    final orgId = org(req);
    final c = category(req, orgId);
    if (c['slug'] == 'general') {
      req.badRequest('The general category cannot be deleted');
    }
    final users = db[InvTables.ingredients].where(
      (i) => i['category_id'] == c['id'],
    );
    if (users.isNotEmpty) {
      final target = req.q('reassign_to');
      if (target == null) {
        req.conflict(
          '${users.length} ingredient(s) use this category. Pass reassign_to '
          'to move them first.',
        );
      }
      if (target == c['id']) {
        req.badRequest('reassign_to must be a different category');
      }
      final to = cats.find(target);
      if (to == null || to['org_id'] != orgId) {
        req.badRequest('Category does not belong to this organization');
      }
      for (final i in users) {
        i['category_id'] = target;
        i['category_slug'] = to['slug'];
        i['category_name'] = to['name'];
      }
    }
    cats.delete(c['id']! as String);
    return MockResponse.empty();
  });
}
