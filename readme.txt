=== Dragon Webhook Manager ===
Contributors: dragoncoreltd
Tags: webhooks, automation, notifications, api, integration
Requires at least: 6.2
Tested up to: 7.1
Requires PHP: 8.0
Stable tag: 1.0.19
License: GPLv2 or later
License URI: https://www.gnu.org/licenses/gpl-2.0.html

Connect your WordPress and WooCommerce store to any service with webhooks. The simplest way to automate your site.

== Description ==

Dragon Webhook Manager lets you send HTTP requests to external services whenever specific events occur on your WordPress site. Perfect for:

* **Slack/Discord notifications** - Get notified when posts are published or comments arrive
* **Zapier/Make integrations** - Trigger complex workflows automatically
* **CRM updates** - Sync user registrations and profile data

= Features =

* **Easy Setup** - No coding required. Point-and-click interface.
* **7 Trigger Events** - Posts, users, and comments
* **Template Variables** - Dynamic payloads with `{{post_title}}`, `{{user_email}}`, etc.
* **Delivery Logs** - Track every webhook with request/response details
* **Test Button** - Verify webhooks before going live
* **Retry Failed** - One-click retry for failed deliveries
* **Settings** - Choose how long delivery logs are kept and how long to wait for an endpoint
* **Extensible** - Other plugins can register their own triggers through the `dragonwebhookmanager_triggers` filter

= Supported Triggers =

**Content**
* Post Published
* Post Updated
* Post Trashed

**Users**
* User Registered
* User Login

**Comments**
* Comment Submitted
* Comment Approved

= Template Variables =

Use variables in your payload to include dynamic data:

`
{
  "text": "New post: {{post_title}}",
  "url": "{{post_url}}",
  "author": "{{post_author_name}}"
}
`

**Global:** `{{site_url}}`, `{{site_name}}`, `{{timestamp_iso}}`
**Posts:** `{{post_id}}`, `{{post_title}}`, `{{post_url}}`, `{{post_author_name}}`
**Users:** `{{user_id}}`, `{{user_email}}`, `{{user_display_name}}`
**Comments:** `{{comment_id}}`, `{{comment_author}}`, `{{comment_content}}`

= Pro Features =

The free plugin is complete on its own: create as many webhooks as you need on every WordPress core trigger. **[Dragon Webhook Manager Pro](https://dragoncore.ltd/plugins/dragon-webhook-manager-pro)** adds:

* **20+ WooCommerce triggers:**
  * Orders: created, paid, completed, cancelled, refunded
  * Customers: registered, updated
  * Products: low stock, out of stock, back in stock
  * Subscriptions: renewed, cancelled, expired
* **Conditional logic** - Only send when order_total > $100
* **HMAC signing** - Secure your webhooks with signatures
* **Auto-retry** - Automatic retry with exponential backoff

WooCommerce order processing and inventory alerts are covered by these triggers.

== Installation ==

1. Upload the plugin files to `/wp-content/plugins/dragon-webhook-manager/`
2. Activate the plugin through the 'Plugins' screen in WordPress
3. Go to Tools → Webhook Manager to create your first webhook

== Frequently Asked Questions ==

= What services can I send webhooks to? =

Any service that accepts HTTP POST/PUT/PATCH requests. Popular examples include Slack, Discord, Zapier, Make (Integromat), custom APIs, and more.

= How do I test a webhook? =

When creating or editing a webhook, click the "Test Webhook" button. This sends a sample payload with test data to verify your configuration. The result is shown on the form; test sends are not added to the delivery logs.

= Can I see what was sent? =

Yes! The Delivery Logs page shows every webhook delivery with full request/response details. You can also retry failed deliveries with one click.

= What happens if a webhook fails? =

Failed deliveries are logged with the error message. You can retry them manually from the logs page.

= How many webhooks can I create? =

As many as you need. There is no cap on the number of webhooks.

= How long are delivery logs kept? =

Seven days by default. Change the retention period (1 to 365 days) and the delivery timeout (5 to 120 seconds) under Tools -> Webhook Manager -> Settings.

= Which post types fire the post triggers? =

Post Published, Post Updated and Post Trashed fire for post types that can be viewed on the front end (posts, pages and public custom post types). Internal records WordPress stores as posts, such as templates, navigation menus and oEmbed caches, never fire them. To include a non-public custom post type, or silence one, use the `dragonwebhookmanager_post_types` filter.

= Which comments fire the comment triggers? =

Comment Submitted and Comment Approved fire for ordinary comments and WooCommerce product reviews. Comment Approved fires once per approval: when a moderator approves a comment (approving it again after unapproving it fires again), or straight away for a comment that is approved on arrival (an administrator's comment, or one from an author with a previously approved comment) or added already approved by code or an import. Records other plugins store as comments, such as WooCommerce order notes or Action Scheduler logs, never fire them, and neither do pingbacks and trackbacks. To change which comment types fire them (for example to add `pingback`), use the `dragonwebhookmanager_comment_types` filter.

= Can I use this with WooCommerce? =

The plugin works alongside WooCommerce but ships no WooCommerce-specific triggers of its own. Other plugins can register additional triggers through the `dragonwebhookmanager_triggers` filter; see the Pro Features section above for an add-on that does.

== Changelog ==

= 1.0.19 =
* Fixed: Comment Approved now also fires for a comment that is approved the moment it is posted (an administrator's comment, or one from an author with a previously approved comment) or added already approved by code or an import. It fires once per approval.
* Fixed: the delivery details of a log entry open again when the request or response holds text such as &quot; (for example a site title with a double quote).
* Fixed: saving the edit form of a webhook that was deleted in the meantime now says so, instead of reporting a save that did not happen.
* Fixed: delivery log pages list every entry exactly once when several deliveries share the same second.
* Changed: the empty Delivery Logs screen no longer says a test send is logged; a test's result is shown on the webhook form.
* Security: every admin request now reads its fields through WordPress's own sanitizers. Header values and payload templates are kept exactly as typed, and URLs are stored as before.

= 1.0.18 =
* Fixed: uninstall deletes data only when the opt-in is clearly on (1, true, yes or on), not for a value set to "false" or "no".

= 1.0.17 =
* Fixed: Comment Submitted and Comment Approved fired for WooCommerce order notes and other internal records. They now fire for comments and product reviews; change this with the dragonwebhookmanager_comment_types filter.
* Log rows always finish, even with unusual response bodies, and the Logs tab is paginated.
* Deleting a webhook tells add-ons, so Pro removes its secret and pending retries.

= 1.0.16 =
* Fixed: PUT and PATCH webhooks are saved with their method.
* Fixed: templates keep their backslashes, so saved payloads stay valid JSON.
* Test sends and retries use the same signing and headers as real deliveries.
* Post triggers skip internal post types such as templates.
* Internal network addresses are refused when saving.
* {{trigger_event}} is now a real variable, and delivery log times show correctly on every server.

= 1.0.15 =
* Fixed: the plugin now runs the template-variable filters, so Dragon Webhook Manager Pro's WooCommerce placeholders are listed and filled.
* Fixed: test sends fill post, user and comment variables with sample data.
* Fixed: delivery log times are stored in UTC, so new entries show correctly on every server. Entries logged by 1.0.14 or earlier keep the database server's clock, so on a server not set to UTC they show shifted by its offset until log retention removes them.
* The default template for new webhooks uses a real variable.
* Every screen, email and alert is now translatable, and translations bundled in the plugin's languages folder now load. Counts use proper plural forms, and numbers and dates follow your site's language.

= 1.0.14 =
* Fixed: when one of this plugin's scheduled tasks needed re-creating, it was scheduled before WordPress had finished loading, which made WordPress log "translation loading was triggered too early" notices that named other plugins. Scheduling now waits until WordPress is ready. The notices only appeared with debug logging switched on.

= 1.0.13 =
* An "Upgrade to Pro" link on the Plugins screen, a one-line pointer at the foot of the plugin's own screens, and a single dismissible note once the plugin has done its job. All three disappear when the Pro add-on is active; nothing in the free plugin is locked or changed.
* New `dragonwebhookmanager_delivery_succeeded` action fires when an endpoint accepts a delivery.

= 1.0.12 =
* Fixed: webhook URLs with an internationalised (non-ASCII) host name, such as https://bücher.example/hook, can now be saved and tested. The host is stored in its ASCII (punycode) form; the delivery safety checks run on that form as before. Plain ASCII URLs are stored exactly as entered.
* Fixed: the webhooks and logs tables are only marked as installed once they really exist, so a failed table creation is retried instead of being skipped.
* Fixed: the one-time move of settings off the old option names only removes the old copy once the new one has been confirmed.
* Fixed: if the tables still cannot be created, the plugin now waits 10 minutes between attempts instead of retrying on every admin page load, and shows administrators a notice naming the missing table(s).
* Delivery log details can be extended by add-ons: the `dragonwebhookmanager_log_details` filter now feeds an "Additional Details" section in the delivery-details modal (Webhook Manager Pro uses it for retry status).

= 1.0.11 =
* Removed the cap on the number of webhooks - create as many as you need.
* The trigger dropdown now lists only triggers that can actually fire on your site; other plugins can register more through the `dragonwebhookmanager_triggers` filter.
* New Settings screen (Tools -> Webhook Manager -> Settings): log retention (1 to 365 days), delivery timeout (5 to 120 seconds), and the delete-data-on-uninstall opt-in.
* Removed the License tab from the free plugin.

= 1.0.9 =
* Compatibility: tested up to WordPress 7.1.
* Housekeeping: corrected the contributor name in the plugin readme.

= 1.0.8 =
* Documentation: the privacy section now accurately describes where webhook data goes.
* Performance: a composite index speeds up webhook lookups on every trigger; schema updates now apply without reactivating.
* Accessibility: icon buttons are screen-reader labelled.

= 1.0.7 =
* Data safety: uninstalling the plugin no longer deletes its data unless you explicitly opt in first - a reinstall now picks up exactly where you left off.

= 1.0.6 =
* New look: the Dragon design system arrives - a consistent Dragon Core header, cleaner tables, and unified status colours. Purely visual; no behaviour changes.

= 1.0.5 =
* Fix: settings could be lost on a deactivate then reactivate update; the migration now carries each value before removing the old copy.

= 1.0.4 =
* Renamed all option, hook, function and constant prefixes to the unique `dragonwebhookmanager_` / `DRAGONWEBHOOKMANAGER_` prefix. Existing settings are migrated automatically on update; configured webhooks and delivery logs are unaffected.

= 1.0.3 =
* Add the integration API for add-ons (re-delivery and logging hooks), so automatic retry and request signing add-ons work correctly.

= 1.0.2 =
* Security: pin each delivery to the IP address that passed the safety check, so a DNS change between the check and the request cannot redirect it to an internal host (DNS-rebinding).
* Security: webhook deliveries no longer follow redirects - a redirect to an internal address would otherwise bypass the safety check. A redirecting endpoint is now reported clearly in the delivery log; point the webhook at the final URL instead.
* Security: an unresolvable webhook host is now blocked rather than allowed through.

= 1.0.1 =
* Security: strengthen the SSRF guard to resolve and check every IPv4 and IPv6 address a webhook host points to (previously only the first IPv4 record), closing an IPv6/multi-record bypass. Adds the `dwm_is_internal_url` filter for operators who deliberately need an internal endpoint.

= 1.0.0 =
* Initial release
* 7 trigger events (posts, users, comments)
* Template variable system
* Delivery logging with retry
* Test webhook functionality

== Privacy Policy ==

Dragon Webhook Manager sends data from your WordPress site to external URLs that you configure. This may include:

* **Post data** - Title, content, URL, author information
* **User data** - Email, username, display name (for user-related triggers)
* **Comment data** - Author, email, content (for comment triggers)
* **Site information** - Site URL, site name

**Important:**
* Data is only sent to webhook URLs that YOU configure
* No data is sent to Dragon Core, and the plugin has no service of its own to send it to
* Data goes only to the endpoints you configure - you choose every destination, and no webhook fires until you create one
* You are responsible for reviewing the terms and privacy policy of any service you send data to, and for ensuring those transfers comply with applicable privacy laws (GDPR, CCPA, etc.)
* Webhook delivery logs are stored locally in your WordPress database and automatically cleaned up after 7 days (configurable under Settings, 1 to 365 days)

For more information, visit [Dragon Core](https://dragoncore.ltd/).

== Upgrade Notice ==

= 1.0.19 =
Comment Approved fires for comments approved on arrival, log details open for every entry, and editing a deleted webhook is reported.

= 1.0.18 =
Uninstall deletes data only when the opt-in is clearly on.

= 1.0.17 =
Comment webhooks no longer fire for WooCommerce order notes.

= 1.0.16 =
Webhook fixes for methods, templates and test sends.

= 1.0.15 =
WooCommerce placeholders from Pro now fill in, and test sends fill every variable.

= 1.0.12 =
Internationalised webhook URLs can now be saved; table-setup reliability fixes. Existing webhooks and logs are unaffected.

= 1.0.11 =
Removes the webhook cap and adds a Settings screen for log retention and delivery timeout. Existing webhooks and logs are unaffected.

= 1.0.0 =
Initial release of Dragon Webhook Manager.
