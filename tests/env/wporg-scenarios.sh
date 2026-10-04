#!/usr/bin/env bash
# Real-HTTP scenarios for the webhook screens, the AJAX handlers and, when the
# Pro add-on is active, the settings it stores inside the free save request.
#
# Usage: tests/env/wporg-scenarios.sh <wp-env dir>
#
# Drives the throwaway env the way a browser does: logs in through
# wp-login.php with a cookie jar, scrapes the real nonce from the Webhooks
# screen, and posts the same fields admin.js posts. Deliveries go to a
# receiver that exists only while this script runs (a must-use plugin that
# answers requests for one marked URL prefix and records them). Only this
# plugin's own rows, posts titled "dwmwporg-..." and options named
# "dwmwporg_..." are created or changed.

set -u -o pipefail

ENV_DIR="${1:?usage: $0 <wp-env dir>}"
ENV_DIR="$(cd "$ENV_DIR" && pwd)"
WORKSPACE=/Users/rich/Sites/wp-plugins
export NODE_OPTIONS="--require $WORKSPACE/force-ipv4.js"

PORT="$(sed -n 's/.*"port":[[:space:]]*\([0-9]*\).*/\1/p' "$ENV_DIR/.wp-env.json" | head -1)"
BASE="http://localhost:${PORT}"
ENV_NAME="$(basename "$ENV_DIR")"
CLI="$(docker ps --format '{{.Names}}' | grep -- "^wp-env-${ENV_NAME}-[0-9a-f]*-cli-1\$" | head -1)"

TMP="$(mktemp -d)"
RUN="$(date +%s)"
MARK="dwmwporg-$RUN"
RECEIVER="https://93.184.216.34/$MARK"

wp() {
	if [ -n "$CLI" ]; then
		docker exec -u www-data "$CLI" wp --path=/var/www/html "$@" 2>/dev/null < /dev/null
	else
		( cd "$ENV_DIR" && "$WORKSPACE/node_modules/.bin/wp-env" run cli wp "$@" 2>/dev/null < /dev/null )
	fi
}

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }

# php '<code>' [arg...] runs the code as admin with the arguments in $A.
php() {
	local code="$1" enc="" a
	shift
	for a in "$@"; do enc+="x$(b64 "$a"),"; done
	wp eval "if ( ! function_exists( 'dwmwporg_all' ) ) { function dwmwporg_all() { global \$wpdb; return array_map( 'maybe_unserialize', \$wpdb->get_col( \"SELECT option_value FROM {\$wpdb->options} WHERE option_name LIKE 'dwmwporg\\\\_cap\\\\_%' ORDER BY option_id\" ) ); } } \$A = array(); foreach ( array_filter( explode( ',', '$enc' ), 'strlen' ) as \$dwmwporg_arg ) { \$A[] = base64_decode( substr( \$dwmwporg_arg, 1 ) ); } wp_set_current_user( get_user_by( 'login', 'admin' )->ID ); $code" | tr -d '\r'
}

PASS=0
FAIL=0
pass() { PASS=$(( PASS + 1 )); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$(( FAIL + 1 )); printf 'FAIL  %s  (%s)\n' "$1" "$2"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "expected [$(printf '%.300s' "$2")], got [$(printf '%.300s' "$3")]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1" "missing [$2] in [$(printf '%.300s' "$3")]" ;; esac; }
hasnt() { case "$3" in *"$2"*) fail "$1" "unexpected [$2]" ;; *) pass "$1" ;; esac; }

LOG_START="$(wp eval 'echo (int) @filesize( WP_CONTENT_DIR . "/debug.log" );' | tr -d '\r\n')"
LOG_START="${LOG_START:-0}"

PRO=0
wp plugin is-active dragon-webhook-manager-pro && PRO=1
FREE_VERSION="$(wp plugin get dragon-webhook-manager --field=version | tr -d '\r\n')"
PRO_VERSION="$( [ "$PRO" = 1 ] && wp plugin get dragon-webhook-manager-pro --field=version | tr -d '\r\n' )"

echo "env=$ENV_NAME base=$BASE run=$RUN log_start=$LOG_START free=$FREE_VERSION pro=${PRO_VERSION:-inactive}"

# --- receiver and clean-up -------------------------------------------------------

purge() {
	php '
		global $wpdb;
		$wpdb->suppress_errors( true );
		$ids = $wpdb->get_col( "SELECT id FROM {$wpdb->prefix}dwm_webhooks WHERE name LIKE \"dwmwporg%\"" );
		foreach ( $ids as $id ) {
			$wpdb->delete( $wpdb->prefix . "dwm_logs", array( "webhook_id" => $id ) );
			$wpdb->delete( $wpdb->prefix . "dwm_webhooks", array( "id" => $id ) );
			$wpdb->query( $wpdb->prepare( "DELETE FROM {$wpdb->prefix}dwmp_meta WHERE object_type = %s AND object_id = %d", "webhook", $id ) );
		}
		$wpdb->query( "DELETE FROM {$wpdb->prefix}dwmp_meta WHERE object_type = \"log\" AND object_id NOT IN ( SELECT id FROM {$wpdb->prefix}dwm_logs )" );
		foreach ( get_posts( array( "s" => "dwmwporg-", "post_status" => "any", "numberposts" => 200, "fields" => "ids" ) ) as $post_id ) {
			wp_delete_post( $post_id, true );
		}
		foreach ( get_posts( array( "s" => "dwmwporg-", "post_type" => "product", "post_status" => "any", "numberposts" => 50, "fields" => "ids" ) ) as $post_id ) {
			wp_delete_post( $post_id, true );
		}
		foreach ( get_comments( array( "search" => "dwmwporg-", "fields" => "ids" ) ) as $comment_id ) {
			wp_delete_comment( $comment_id, true );
		}
		wp_unschedule_hook( "dwmp_retry_webhook" );
		$wpdb->query( "DELETE FROM {$wpdb->options} WHERE option_name LIKE \"dwmwporg\\_cap\\_%\"" );
	' >/dev/null
}

finish() {
	purge
	wp eval '@unlink( WPMU_PLUGIN_DIR . "/dwmwporg-receiver.php" );' >/dev/null
	rm -rf "$TMP"
}
trap finish EXIT

purge

RECEIVER_CODE='<?php
// Receiver for the Dragon Webhook Manager scenario script. Safe to delete.
add_filter(
	"pre_http_request",
	static function ( $pre, $args, $url ) {
		if ( 0 !== strpos( (string) $url, "https://93.184.216.34/dwmwporg-" ) ) {
			return $pre;
		}
		// One row per request, so concurrent requests never overwrite each other.
		add_option(
			"dwmwporg_cap_" . str_replace( ".", "", uniqid( "", true ) ) . wp_rand(),
			array(
				"url"     => (string) $url,
				"method"  => (string) $args["method"],
				"headers" => (array) $args["headers"],
				"body"    => base64_encode( (string) $args["body"] ),
			),
			"",
			false
		);
		return array(
			"headers"  => array(),
			"body"     => "{\"ok\":true}",
			"response" => array(
				"code"    => false !== strpos( (string) $url, "/fail" ) ? 500 : 200,
				"message" => "OK",
			),
			"cookies"  => array(),
			"filename" => null,
		);
	},
	10,
	3
);
'
php 'wp_mkdir_p( WPMU_PLUGIN_DIR ); echo file_put_contents( WPMU_PLUGIN_DIR . "/dwmwporg-receiver.php", $A[0] ) ? "ok" : "no";' "$RECEIVER_CODE" >/dev/null

# captures <marker> -> number of recorded requests whose URL contains the marker.
captures() {
	php '$n = 0; foreach ( dwmwporg_all() as $c ) { if ( false !== strpos( $c["url"], $A[0] ) && ( ! isset( $A[1] ) || false !== strpos( base64_decode( $c["body"] ), $A[1] ) ) ) { $n++; } } echo $n;' "$@"
}

# captured <marker> <method|url|body|header:Name> [body text] -> that part of
# the latest recorded request for the marker (and containing the body text),
# base64-encoded.
captured() {
	php '$hit = null; foreach ( dwmwporg_all() as $c ) { if ( false !== strpos( $c["url"], $A[0] ) && ( ! isset( $A[2] ) || false !== strpos( base64_decode( $c["body"] ), $A[2] ) ) ) { $hit = $c; } }
		if ( null === $hit ) { echo "none"; return; }
		if ( "body" === $A[1] ) { echo $hit["body"]; return; }
		if ( 0 === strpos( $A[1], "header:" ) ) { $name = substr( $A[1], 7 ); echo isset( $hit["headers"][ $name ] ) ? base64_encode( (string) $hit["headers"][ $name ] ) : "absent"; return; }
		echo base64_encode( (string) $hit[ $A[1] ] );' "$@"
}

# column <webhook id> <column> -> the stored column, base64-encoded.
column() {
	php 'global $wpdb; $row = $wpdb->get_row( $wpdb->prepare( "SELECT * FROM {$wpdb->prefix}dwm_webhooks WHERE id = %d", (int) $A[0] ), ARRAY_A ); echo isset( $row[ $A[1] ] ) ? base64_encode( (string) $row[ $A[1] ] ) : "norow";' "$@"
}

# stored_header <webhook id> <name> -> one stored header value, base64-encoded.
stored_header() {
	php 'global $wpdb; $h = json_decode( (string) $wpdb->get_var( $wpdb->prepare( "SELECT headers FROM {$wpdb->prefix}dwm_webhooks WHERE id = %d", (int) $A[0] ) ), true ); echo isset( $h[ $A[1] ] ) ? base64_encode( (string) $h[ $A[1] ] ) : "absent";' "$@"
}

# Everything a refused request must leave alone.
snapshot() {
	php 'global $wpdb; $wpdb->suppress_errors( true );
		echo md5( wp_json_encode( array(
			$wpdb->get_results( "SELECT * FROM {$wpdb->prefix}dwm_webhooks ORDER BY id" ),
			$wpdb->get_results( "SELECT id, webhook_id, status FROM {$wpdb->prefix}dwm_logs ORDER BY id" ),
			$wpdb->get_results( "SELECT * FROM {$wpdb->prefix}dwmp_meta ORDER BY id" ),
			dwmwporg_all(),
		) ) );'
}

# --- users and cookies -----------------------------------------------------------

SUB=dwmwporg_sub
wp user get "$SUB" --field=ID >/dev/null || wp user create "$SUB" "$SUB@example.test" --role=subscriber --user_pass=dwmwporg-pass >/dev/null
wp user update "$SUB" --user_pass=dwmwporg-pass >/dev/null

login() {
	local jar="$1" user="$2" pass="$3"
	curl -s -o /dev/null -c "$jar" "$BASE/wp-login.php"
	curl -s -o /dev/null -b "$jar" -c "$jar" \
		--data-urlencode "log=$user" --data-urlencode "pwd=$pass" \
		--data-urlencode "wp-submit=Log In" --data-urlencode "testcookie=1" \
		--data-urlencode "redirect_to=$BASE/wp-admin/" "$BASE/wp-login.php"
}

ADMIN_JAR="$TMP/admin.jar"
SUB_JAR="$TMP/sub.jar"
login "$ADMIN_JAR" admin password
login "$SUB_JAR" "$SUB" dwmwporg-pass

SCREEN="$BASE/wp-admin/tools.php?page=dragon-webhook-manager"
LIST="$(curl -s -b "$ADMIN_JAR" "$SCREEN")"
NONCE="$(printf '%s' "$LIST" | sed -n 's/.*var dwmAdmin = {.*"nonce":"\([0-9a-f]*\)".*/\1/p' | head -1)"
if [ -z "$NONCE" ]; then
	echo "could not scrape the admin nonce; aborting"
	exit 1
fi
pass "admin nonce scraped from the Webhooks screen"

# A subscriber never sees the screen, so mint the nonce they would hold from
# their own session (the nonce is bound to the session token).
SUB_COOKIE="$(awk '$6 ~ /^wordpress_logged_in_/ { print $7 }' "$SUB_JAR" | head -1)"
SUB_NONCE="$(wp eval "\$_COOKIE[ LOGGED_IN_COOKIE ] = urldecode( '$SUB_COOKIE' ); wp_set_current_user( get_user_by( 'login', '$SUB' )->ID ); echo wp_create_nonce( 'dragonwebhookmanager_ajax_nonce' );" | tr -d '\r\n')"
[ -n "$SUB_NONCE" ] && pass "subscriber nonce minted from their session" || fail "subscriber nonce minted" "empty"

# ajax <jar> <field=value>... -> prints "<status>|<body>"
ajax() {
	local jar="$1"
	shift
	local args=() f
	for f in "$@"; do args+=( --data-urlencode "$f" ); done
	curl -s -b "$jar" -w '|%{http_code}' "${args[@]}" "$BASE/wp-admin/admin-ajax.php" | awk -F'|' '{ status=$NF; sub(/\|[0-9]+$/, ""); print status "|" $0 }'
}

# refused <label> <action> <field=value>...
# A missing nonce and a bad nonce end with core's "-1" and 403; a subscriber
# holding their own valid nonce gets the plugin's JSON refusal. Nothing the
# plugin stores, and nothing the receiver saw, changes across all three.
refused() {
	local label="$1" action="$2"
	shift 2
	local before after r
	before="$(snapshot)"
	r="$(ajax "$ADMIN_JAR" "action=$action" "$@")"
	eq "$label: missing nonce refused" '403|-1' "$r"
	r="$(ajax "$ADMIN_JAR" "action=$action" "nonce=0badc0ffee" "$@")"
	eq "$label: bad nonce refused" '403|-1' "$r"
	r="$(ajax "$SUB_JAR" "action=$action" "nonce=$SUB_NONCE" "$@")"
	eq "$label: subscriber refused" '200|{"success":false,"data":{"message":"Permission denied."}}' "$r"
	after="$(snapshot)"
	eq "$label: nothing changed by the refused requests" "$before" "$after"
}

saved_id() { printf '%s' "$1" | sed -n 's/.*"webhook_id":"\{0,1\}\([0-9][0-9]*\).*/\1/p'; }

# --- fixtures ----------------------------------------------------------------------

URL_A="$RECEIVER/a%20b/in?x=1&y%5B%5D=2&z=c+d&w=%E2%9C%93#part"
TEMPLATE=$'{\r\n\t"text": "a%20b+c <b>bold</b> & \\"quoted\\" it\'s <unclosed",\r\n\t"path": "C:\\\\dir",\r\n\t"multi": "Zo\xc3\xab \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e",\r\n\t"list": [1,2]\r\n}  '
HEADERS=$'Authorization: Bearer ab%2Fcd+ef==\r\nX-Markup: <b>bold</b> & <unclosed\r\nX-Query: a=1&b[]=2&c=%20\r\nX-Quotes: it\'s "quoted" \\ back\\\\slash\r\nX-Multibyte: Zo\xc3\xab \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e\r\nBad Name: dropped'
H_AUTH='Bearer ab%2Fcd+ef=='
H_MARKUP='<b>bold</b> & <unclosed'
H_QUERY='a=1&b[]=2&c=%20'
H_QUOTES=$'it\'s "quoted" \\ back\\\\slash'
H_MULTI=$'Zo\xc3\xab \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e'

# --- save: create ------------------------------------------------------------------

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
	"name=$MARK-a" "description=First line" "trigger_event=comment_approved" \
	"url=$URL_A" "method=PATCH" "headers=$HEADERS" "payload_template=$TEMPLATE")"
has "save: a new webhook is stored" '200|{"success":true' "$R"
ID_A="$(saved_id "$R")"
[ -n "$ID_A" ] && pass "save: the response names the new webhook" || fail "save: the response names the new webhook" "$R"
ID_A="${ID_A:-0}"

eq "save: URL stored byte for byte" "$(b64 "$URL_A")" "$(column "$ID_A" url)"
eq "save: payload template stored byte for byte" "$(b64 "$TEMPLATE")" "$(column "$ID_A" payload_template)"
eq "save: method stored" "$(b64 PATCH)" "$(column "$ID_A" method)"
eq "save: trigger stored" "$(b64 comment_approved)" "$(column "$ID_A" trigger_event)"
eq "save: an unchecked Active box stores inactive" "$(b64 0)" "$(column "$ID_A" is_active)"
eq "save: Authorization header value kept" "$(b64 "$H_AUTH")" "$(stored_header "$ID_A" Authorization)"
eq "save: header value with markup kept" "$(b64 "$H_MARKUP")" "$(stored_header "$ID_A" X-Markup)"
eq "save: header value with a query string kept" "$(b64 "$H_QUERY")" "$(stored_header "$ID_A" X-Query)"
eq "save: header value with quotes and backslashes kept" "$(b64 "$H_QUOTES")" "$(stored_header "$ID_A" X-Quotes)"
eq "save: multibyte header value kept" "$(b64 "$H_MULTI")" "$(stored_header "$ID_A" X-Multibyte)"
eq "save: a header with an invalid name is dropped" "absent" "$(stored_header "$ID_A" 'Bad Name')"

# --- save: update ------------------------------------------------------------------

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_A" \
	"name=$MARK-a2" "trigger_event=comment_approved" "url=$RECEIVER/updated" "method=put" \
	"headers=X-One: 1" "payload_template={\"updated\":true}")"
has "update: the webhook is saved" '200|{"success":true' "$R"
eq "update: the same webhook was changed" "$ID_A" "$(saved_id "$R")"
eq "update: name changed" "$(b64 "$MARK-a2")" "$(column "$ID_A" name)"
eq "update: URL changed" "$(b64 "$RECEIVER/updated")" "$(column "$ID_A" url)"
eq "update: lower-case method stored upper-case" "$(b64 PUT)" "$(column "$ID_A" method)"
eq "update: headers replaced" "$(b64 '{"X-One":"1"}')" "$(column "$ID_A" headers)"
eq "update: template replaced" "$(b64 '{"updated":true}')" "$(column "$ID_A" payload_template)"
eq "update: an unchecked Active box stores inactive" "$(b64 0)" "$(column "$ID_A" is_active)"

# --- save: refusals and malformed input ------------------------------------------

refused "save (create)" dragonwebhookmanager_save_webhook "name=$MARK-refused" "trigger_event=comment_approved" "url=$RECEIVER/refused" "dwmp_webhook_secret=refused-secret" "dwmp_retry_enabled=1"
refused "save (update)" dragonwebhookmanager_save_webhook "id=$ID_A" "name=$MARK-refused" "trigger_event=post_published" "url=$RECEIVER/refused" "dwmp_webhook_secret=refused-secret" "dwmp_remove_secret=1"

BEFORE="$(snapshot)"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "name=$MARK-x" "trigger_event=comment_approved" "url=http://127.0.0.1/hook")"
eq "save: an internal address is refused" '200|{"success":false,"data":{"message":"Requests to internal or private IP addresses are not allowed."}}' "$R"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "name=$MARK-x" "trigger_event=comment_approved" "url=javascript:alert(1)")"
has "save: a script URL is refused" '"success":false' "$R"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "trigger_event=comment_approved" "url=$RECEIVER/x")"
eq "save: a missing name is refused" '200|{"success":false,"data":{"message":"Name, trigger, and URL are required."}}' "$R"
eq "save: refused input stored nothing" "$BEFORE" "$(snapshot)"

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "name=$MARK-arrays" "trigger_event=comment_approved" \
	"url=$RECEIVER/arrays" "method[]=PUT" "headers[]=X-A: 1" "payload_template[]={}")"
has "save: fields sent as arrays do not break the save" '200|{"success":true' "$R"
ID_ARR="$(saved_id "$R")"
ID_ARR="${ID_ARR:-0}"
eq "save: an array method falls back to POST" "$(b64 POST)" "$(column "$ID_ARR" method)"
eq "save: array headers store none" "$(b64 '[]')" "$(column "$ID_ARR" headers)"
eq "save: an array template stores an empty one" "" "$(column "$ID_ARR" payload_template)"

# --- screens and their GET parameters -----------------------------------------------

screen() { curl -s -b "$1" -w '|%{http_code}' "$2"; }

R="$(screen "$ADMIN_JAR" "$SCREEN")"
has "screen: list loads" '|200' "$R"
has "screen: list shows the saved webhook" "$MARK-a2" "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit")"
has "screen: new-webhook form loads" 'id="dwm-webhook-form"' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit&id=$ID_A")"
has "screen: edit form shows the saved name" "value=\"$MARK-a2\"" "$R"
has "screen: edit form shows the saved template" '{&quot;updated&quot;:true}' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit&id=999999999")"
has "screen: edit form for an unknown ID still loads" 'id="dwm-webhook-form"' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit&id=abc")"
has "screen: edit form with a non-numeric ID still loads" 'id="dwm-webhook-form"' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs")"
has "screen: logs load without filters" 'id="dwm-filter-webhook"' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=$ID_A&paged=2")"
has "screen: logs load with a webhook filter and a page" '|200' "$R"
has "screen: logs keep the chosen webhook selected" "value=\"$ID_A\"" "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=abc&paged=-3")"
has "screen: logs load with junk filter values" 'id="dwm-filter-webhook"' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=settings")"
has "screen: settings load" '|200' "$R"
has "screen: settings show the retention field" 'dragonwebhookmanager_log_retention_days' "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view[]=logs&tab[]=license")"
has "screen: array view and tab values fall back to the list" "$MARK-a2" "$R"
R="$(screen "$ADMIN_JAR" "$SCREEN&view=nonsense&tab=nonsense")"
has "screen: unknown view and tab fall back to the list" "$MARK-a2" "$R"
R="$(screen "$SUB_JAR" "$SCREEN")"
has "screen: a subscriber is refused" '|403' "$R"
hasnt "screen: a subscriber sees no webhook" "$MARK-a2" "$R"

# --- test handler -------------------------------------------------------------------

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" \
	"name=$MARK-unsaved" "trigger_event=post_published" "url=  $RECEIVER/test-unsaved?q=a%20b&r%5B%5D=1  " \
	"method=put" "headers=$HEADERS" "payload_template=$TEMPLATE")"
has "test: an unsaved form is delivered" '200|{"success":true' "$R"
eq "test: one request reached the receiver" "1" "$(captures "$MARK/test-unsaved")"
eq "test: URL sent trimmed and otherwise unchanged" "$(b64 "$RECEIVER/test-unsaved?q=a%20b&r%5B%5D=1")" "$(captured "$MARK/test-unsaved" url)"
eq "test: method sent upper-case" "$(b64 PUT)" "$(captured "$MARK/test-unsaved" method)"
eq "test: payload sent byte for byte" "$(b64 "$TEMPLATE")" "$(captured "$MARK/test-unsaved" body)"
eq "test: Authorization header sent as typed" "$(b64 "$H_AUTH")" "$(captured "$MARK/test-unsaved" header:Authorization)"
eq "test: header with markup sent as typed" "$(b64 "$H_MARKUP")" "$(captured "$MARK/test-unsaved" header:X-Markup)"
eq "test: header with quotes and backslashes sent as typed" "$(b64 "$H_QUOTES")" "$(captured "$MARK/test-unsaved" header:X-Quotes)"
eq "test: multibyte header sent as typed" "$(b64 "$H_MULTI")" "$(captured "$MARK/test-unsaved" header:X-Multibyte)"

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "id=$ID_A" \
	"trigger_event=comment_approved" "url=$RECEIVER/test-edited" "method=POST" "headers=X-Edited: yes" "payload_template={\"edited\":1}")"
has "test: a saved webhook is tested with the form's edits" '200|{"success":true' "$R"
eq "test: the edited URL was used" "1" "$(captures "$MARK/test-edited")"
eq "test: the edited payload was sent" "$(b64 '{"edited":1}')" "$(captured "$MARK/test-edited" body)"
eq "test: testing did not save the edits" "$(b64 "$RECEIVER/updated")" "$(column "$ID_A" url)"

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "id=$ID_A")"
has "test: a saved webhook is tested as stored" '200|{"success":true' "$R"
eq "test: the stored URL was used" "1" "$(captures "$MARK/updated")"

BEFORE="$(snapshot)"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "url=javascript:alert(1)")"
eq "test: a refused URL is reported as unusable" '200|{"success":false,"data":{"message":"That URL could not be used. Enter a full https:\/\/ address."}}' "$R"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "url=   ")"
eq "test: a blank URL is reported as missing" '200|{"success":false,"data":{"message":"URL is required."}}' "$R"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "url[]=$RECEIVER/array")"
eq "test: a URL sent as an array is reported as missing" '200|{"success":false,"data":{"message":"URL is required."}}' "$R"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "url=$RECEIVER/test-arrays" "method[]=PUT" "headers[]=X-A: 1" "payload_template[]={}")"
has "test: other fields sent as arrays do not break the test" '200|{"success":true' "$R"
eq "test: an array method falls back to POST" "$(b64 POST)" "$(captured "$MARK/test-arrays" method)"
eq "test: an array template sends an empty body" "" "$(captured "$MARK/test-arrays" body)"

refused "test" dragonwebhookmanager_test_webhook "id=$ID_A" "url=$RECEIVER/test-refused" "payload_template={}"
eq "test: refused requests sent nothing" "0" "$(captures "$MARK/test-refused")"

# --- toggle and delete ---------------------------------------------------------------

refused "toggle" dragonwebhookmanager_toggle_webhook "id=$ID_A"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_A")"
has "toggle: the webhook is switched on" '"success":true' "$R"
eq "toggle: stored active" "$(b64 1)" "$(column "$ID_A" is_active)"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_A")"
has "toggle: the webhook is switched off again" '"success":true' "$R"
eq "toggle: stored inactive" "$(b64 0)" "$(column "$ID_A" is_active)"

refused "delete" dragonwebhookmanager_delete_webhook "id=$ID_ARR"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_delete_webhook "nonce=$NONCE" "id=$ID_ARR")"
eq "delete: the webhook is deleted" '200|{"success":true,"data":{"message":"Webhook deleted."}}' "$R"
eq "delete: the row is gone" "norow" "$(column "$ID_ARR" name)"

BEFORE="$(snapshot)"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_ARR" \
	"name=$MARK-ghost" "trigger_event=comment_approved" "url=$RECEIVER/ghost" "dwmp_webhook_secret=ghost-secret" "dwmp_retry_enabled=1")"
eq "save: editing a deleted webhook is refused" '200|{"success":false,"data":{"message":"Webhook not found. It may have been deleted."}}' "$R"
eq "save: editing a deleted webhook stores nothing, Pro settings included" "$BEFORE" "$(snapshot)"
eq "save: editing a deleted webhook does not recreate it" "norow" "$(column "$ID_ARR" name)"

# --- comments approved on arrival and by a moderator -----------------------------------

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
	"name=$MARK-capproved" "trigger_event=comment_approved" "url=$RECEIVER/capproved" "payload_template={\"c\":\"{{comment_content}}\"}" "is_active=1")"
ID_CAPP="$(saved_id "$R")"
ID_CAPP="${ID_CAPP:-0}"
CPOST="$(wp post create --post_type=post --post_status=publish --post_title="$MARK-cpost" --comment_status=open --user=admin --porcelain | tr -d '\r\n')"
curl -s -o /dev/null -b "$ADMIN_JAR" --data-urlencode "comment_post_ID=$CPOST" --data-urlencode "comment=$MARK-onarrival" "$BASE/wp-comments-post.php"
eq "comment approved: an administrator's comment is approved on arrival" "1" "$(php 'global $wpdb; echo (int) $wpdb->get_var( $wpdb->prepare( "SELECT comment_approved FROM {$wpdb->comments} WHERE comment_content = %s", $A[0] ) );' "$MARK-onarrival")"
eq "comment approved: approval on arrival fires Comment Approved exactly once" "1" "$(captures "$MARK/capproved" "$MARK-onarrival")"
HELD="$(wp comment create --comment_post_ID="$CPOST" --comment_content="$MARK-held" --comment_author=Visitor --comment_author_email="v$RUN@example.test" --comment_approved=0 --porcelain | tr -d '\r\n')"
eq "comment approved: a held comment fires nothing yet" "0" "$(captures "$MARK/capproved" "$MARK-held")"
wp comment approve "$HELD" >/dev/null
eq "comment approved: approving a held comment fires Comment Approved exactly once" "1" "$(captures "$MARK/capproved" "$MARK-held")"
ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_CAPP" >/dev/null

# --- a triggered delivery, retry and clear logs --------------------------------------

R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
	"name=$MARK-fail" "trigger_event=post_published" "url=$RECEIVER/fail" "method=POST" \
	"headers=$HEADERS" "payload_template={\"title\":\"{{post_title}}\"}" "is_active=1")"
ID_FAIL="$(saved_id "$R")"
ID_FAIL="${ID_FAIL:-0}"
eq "save: a checked Active box stores active" "$(b64 1)" "$(column "$ID_FAIL" is_active)"
wp post create --post_type=post --post_status=publish --post_title="$MARK-post-1" --user=admin --porcelain >/dev/null
eq "trigger: publishing a post delivers the webhook" "1" "$(captures "$MARK/fail" "$MARK-post-1")"
eq "trigger: the stored template is filled in" "$(b64 "{\"title\":\"$MARK-post-1\"}")" "$(captured "$MARK/fail" body "$MARK-post-1")"
eq "trigger: stored headers are sent as typed" "$(b64 "$H_QUOTES")" "$(captured "$MARK/fail" header:X-Quotes "$MARK-post-1")"
ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_FAIL" >/dev/null
LOG_ID="$(php 'global $wpdb; echo (int) $wpdb->get_var( $wpdb->prepare( "SELECT id FROM {$wpdb->prefix}dwm_logs WHERE webhook_id = %d AND status = %s ORDER BY id DESC LIMIT 1", (int) $A[0], "failed" ) );' "$ID_FAIL")"
[ "${LOG_ID:-0}" -gt 0 ] && pass "trigger: the failed delivery is logged" || fail "trigger: the failed delivery is logged" "no failed log row"

R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=$ID_FAIL")"
has "screen: logs list the failed delivery" "$MARK-fail" "$R"

refused "retry" dragonwebhookmanager_retry_delivery "log_id=$LOG_ID"
SENT_BEFORE="$(captures "$MARK/fail" "$MARK-post-1")"
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_retry_delivery "nonce=$NONCE" "log_id=$LOG_ID")"
has "retry: the delivery is sent again and its failure reported" '"success":false' "$R"
has "retry: the endpoint status is reported" '"response_code":500' "$R"
eq "retry: one more request reached the receiver" "$(( SENT_BEFORE + 1 ))" "$(captures "$MARK/fail" "$MARK-post-1")"
eq "retry: the same body was resent" "$(b64 "{\"title\":\"$MARK-post-1\"}")" "$(captured "$MARK/fail" body "$MARK-post-1")"

# A delivery whose body holds a character reference still opens in the modal.
ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_FAIL" >/dev/null
wp post create --post_type=post --post_status=publish --post_title="$MARK-q&quot;x" --user=admin --porcelain >/dev/null
ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_FAIL" >/dev/null
R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=$ID_FAIL")"
has "logs: the delivery row reaches the details button with its ampersand escaped" 'q\u0026quot;x' "$R"
hasnt "logs: no character reference is left in the row for the browser to decode" "$MARK-q&quot;x" "$R"
hasnt "logs: the empty-state sentence no longer promises logged tests" 'to see one now' "$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=999999999")"

refused "clear logs" dragonwebhookmanager_clear_logs
R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_clear_logs "nonce=$NONCE")"
eq "clear logs: the logs are cleared" '200|{"success":true,"data":{"message":"Logs cleared."}}' "$R"
eq "clear logs: no log rows remain" "0" "$(php 'global $wpdb; echo (int) $wpdb->get_var( "SELECT COUNT(*) FROM {$wpdb->prefix}dwm_logs" );')"
php 'wp_unschedule_hook( "dwmp_retry_webhook" );' >/dev/null

# --- Pro: settings stored inside the free save request --------------------------------

if [ "$PRO" = 1 ]; then
	php 'update_option( "dwmp_license", array( "license_key" => \DragonWebhookManagerPro\Crypto::encrypt( "DCP-WPORG-SCENARIO-0001" ), "status" => "active", "expires_at" => gmdate( "Y-m-d H:i:s", time() + 30 * DAY_IN_SECONDS ) ), false ); delete_transient( "dwmp_license_valid" );' >/dev/null
	eq "pro: the local licence is accepted" "yes" "$(php 'echo ( new \DragonWebhookManagerPro\License() )->is_valid() ? "yes" : "no";')"

	meta() { php 'echo wp_json_encode( \DragonWebhookManagerPro\Pro_Meta::get( "webhook", (int) $A[0], $A[1] ) );' "$@"; }
	secret() { php '$s = \DragonWebhookManagerPro\Pro_Meta::get( "webhook", (int) $A[0], "secret" ); echo is_string( $s ) ? base64_encode( (string) \DragonWebhookManagerPro\Signature::read_secret( $s ) ) : "none";' "$1"; }

	R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit")"
	has "pro: the form offers a signing secret" 'name="dwmp_webhook_secret"' "$R"
	has "pro: the form offers conditions" 'name="dwmp_conditions[0][field]"' "$R"
	has "pro: the form offers automatic retries" 'name="dwmp_retry_enabled"' "$R"
	R="$(screen "$ADMIN_JAR" "$SCREEN&tab=license")"
	has "pro: the License tab loads" '|200' "$R"
	has "pro: the licence notice is written as text" '$("<p></p>").text(text)' "$R"
	hasnt "pro: the licence notice is never built as HTML" '.html("<p>" + text' "$R"
	R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit")"
	has "pro: the refund trigger says it fires on a full refund" 'Order Fully Refunded' "$R"
	has "pro: the note trigger says it fires on a customer note" 'Customer Note Added' "$R"
	has "pro: the signature help says the request ID is not signed" 'X-Webhook-Id is informational and not signed' "$R"

	SECRET_TYPED=$'  whsec_ab%2Fcd+ef<gh>&"q\'\\z[] \xc3\xa9\xe6\x97\xa5  '
	SECRET=$'whsec_ab%2Fcd+ef<gh>&"q\'\\z[] \xc3\xa9\xe6\x97\xa5'

	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
		"name=$MARK-pro" "trigger_event=post_published" "url=$RECEIVER/pro" "method=POST" \
		"payload_template={\"title\":\"{{post_title}}\"}" "is_active=1" \
		"dwmp_webhook_secret=$SECRET_TYPED" "dwmp_remove_secret=0" "dwmp_retry_enabled=1" \
		"dwmp_conditions[0][field]=post_id" "dwmp_conditions[0][operator]=<" "dwmp_conditions[0][value]=999999999" \
		"dwmp_conditions[1][field]=post_title" "dwmp_conditions[1][operator]=CONTAINS" "dwmp_conditions[1][value]=$MARK" \
		"dwmp_conditions[2][field]=post_id" "dwmp_conditions[2][operator]=<=" "dwmp_conditions[2][value]=999999999" \
		"dwmp_conditions[3][field]=post_type" "dwmp_conditions[3][operator]=!=" "dwmp_conditions[3][value]=page" \
		"dwmp_conditions[4][field]=post_id" "dwmp_conditions[4][operator]=>=" "dwmp_conditions[4][value]=1" \
		"dwmp_conditions[5][field]=" "dwmp_conditions[5][operator]==" "dwmp_conditions[5][value]=")"
	has "pro: a webhook with Pro settings is saved" '200|{"success":true' "$R"
	ID_PRO="$(saved_id "$R")"
	ID_PRO="${ID_PRO:-0}"
	eq "pro: the secret is stored as typed, ends trimmed" "$(b64 "$SECRET")" "$(secret "$ID_PRO")"
	eq "pro: the secret is encrypted at rest" "yes" "$(php '$s = \DragonWebhookManagerPro\Pro_Meta::get( "webhook", (int) $A[0], "secret" ); echo is_string( $s ) && 0 === strpos( $s, "DRGNc1:" ) ? "yes" : "no";' "$ID_PRO")"
	eq "pro: retries are stored as enabled" '1' "$(meta "$ID_PRO" retry_enabled | tr -d '"')"
	eq "pro: every condition keeps its operator" \
		"[{\"field\":\"post_id\",\"operator\":\"<\",\"value\":\"999999999\"},{\"field\":\"post_title\",\"operator\":\"CONTAINS\",\"value\":\"$MARK\"},{\"field\":\"post_id\",\"operator\":\"<=\",\"value\":\"999999999\"},{\"field\":\"post_type\",\"operator\":\"!=\",\"value\":\"page\"},{\"field\":\"post_id\",\"operator\":\">=\",\"value\":\"1\"}]" \
		"$(php 'echo json_encode( \DragonWebhookManagerPro\Pro_Meta::get( "webhook", (int) $A[0], "conditions" ), JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE );' "$ID_PRO")"

	R="$(screen "$ADMIN_JAR" "$SCREEN&view=edit&id=$ID_PRO")"
	has "pro: the edit form shows the saved conditions" "value=\"999999999\"" "$R"
	hasnt "pro: the edit form never shows the secret" 'whsec_ab' "$R"

	wp post create --post_type=post --post_status=publish --post_title="$MARK-post-2" --user=admin --porcelain >/dev/null
	eq "pro: a post matching the conditions is delivered" "1" "$(captures "$MARK/pro" "$MARK-post-2")"
	eq "pro: the delivery is signed with the saved secret" "yes" "$(php '
		$hit = null; foreach ( dwmwporg_all() as $c ) { if ( false !== strpos( $c["url"], $A[0] ) && false !== strpos( base64_decode( $c["body"] ), $A[2] ) ) { $hit = $c; } }
		$ts = (int) ( $hit["headers"]["X-Webhook-Timestamp"] ?? 0 );
		echo $hit && hash_equals( "sha256=" . hash_hmac( "sha256", $ts . "." . base64_decode( $hit["body"] ), $A[1] ), (string) ( $hit["headers"]["X-Webhook-Signature"] ?? "" ) ) ? "yes" : "no";' "$MARK/pro" "$SECRET" "$MARK-post-2")"

	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_test_webhook "nonce=$NONCE" "id=$ID_PRO" "url=$RECEIVER/pro-test" "payload_template={\"t\":1}")"
	has "pro: a test of the saved webhook is delivered" '"success":true' "$R"
	eq "pro: the test request is signed with the saved secret" "yes" "$(php '
		$hit = null; foreach ( dwmwporg_all() as $c ) { if ( false !== strpos( $c["url"], $A[0] ) && false !== strpos( base64_decode( $c["body"] ), $A[2] ) ) { $hit = $c; } }
		$ts = (int) ( $hit["headers"]["X-Webhook-Timestamp"] ?? 0 );
		echo $hit && hash_equals( "sha256=" . hash_hmac( "sha256", $ts . "." . base64_decode( $hit["body"] ), $A[1] ), (string) ( $hit["headers"]["X-Webhook-Signature"] ?? "" ) ) ? "yes" : "no";' "$MARK/pro-test" "$SECRET" '{"t":1}')"

	# The same webhook with a "less than" condition no post can meet.
	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_PRO" \
		"name=$MARK-pro" "trigger_event=post_published" "url=$RECEIVER/pro" "method=POST" \
		"payload_template={\"title\":\"{{post_title}}\"}" "is_active=1" \
		"dwmp_webhook_secret=" "dwmp_remove_secret=0" \
		"dwmp_conditions[0][field]=post_id" "dwmp_conditions[0][operator]=<" "dwmp_conditions[0][value]=1")"
	has "pro: the webhook is saved again with an empty secret box" '200|{"success":true' "$R"
	eq "pro: an empty secret box keeps the stored secret" "$(b64 "$SECRET")" "$(secret "$ID_PRO")"
	eq "pro: an unchecked retry box stores retries off" '0' "$(meta "$ID_PRO" retry_enabled | tr -d '"')"
	eq "pro: the conditions are replaced" '[{"field":"post_id","operator":"<","value":"1"}]' "$(meta "$ID_PRO" conditions)"
	wp post create --post_type=post --post_status=publish --post_title="$MARK-post-3" --user=admin --porcelain >/dev/null
	eq "pro: a post failing the less-than condition is not delivered" "0" "$(captures "$MARK/pro" "$MARK-post-3")"

	refused "pro save" dragonwebhookmanager_save_webhook "id=$ID_PRO" "name=$MARK-pro" "trigger_event=post_published" "url=$RECEIVER/pro" \
		"dwmp_webhook_secret=refused-secret" "dwmp_remove_secret=1" "dwmp_retry_enabled=1" "dwmp_conditions[0][field]=post_type" "dwmp_conditions[0][operator]==" "dwmp_conditions[0][value]=page"
	eq "pro: refused requests left the secret alone" "$(b64 "$SECRET")" "$(secret "$ID_PRO")"

	# The saved action fired outside a verified request stores nothing; with
	# the request's nonce and an administrator it stores the posted settings.
	BEFORE="$(snapshot)"
	php '$_POST = array( "id" => $A[0], "dwmp_webhook_secret" => "unverified-secret", "dwmp_retry_enabled" => "1", "dwmp_conditions" => array( array( "field" => "x", "operator" => "=", "value" => "y" ) ) );
		do_action( "dragonwebhookmanager_webhook_saved", (int) $A[0], array() );' "$ID_PRO" >/dev/null
	eq "pro: the saved action without a nonce stores nothing" "$BEFORE" "$(snapshot)"
	php '$_POST = array( "id" => $A[0], "dwmp_webhook_secret" => "unverified-secret", "dwmp_remove_secret" => "1" ); $_REQUEST["nonce"] = "0badc0ffee";
		do_action( "dragonwebhookmanager_webhook_saved", (int) $A[0], array() );' "$ID_PRO" >/dev/null
	eq "pro: the saved action with a bad nonce stores nothing" "$BEFORE" "$(snapshot)"
	php 'wp_set_current_user( get_user_by( "login", $A[1] )->ID ); $_REQUEST["nonce"] = wp_create_nonce( "dragonwebhookmanager_ajax_nonce" );
		$_POST = array( "id" => $A[0], "dwmp_webhook_secret" => "subscriber-secret", "dwmp_remove_secret" => "1" );
		do_action( "dragonwebhookmanager_webhook_saved", (int) $A[0], array() );' "$ID_PRO" "$SUB" >/dev/null
	eq "pro: the saved action for a subscriber stores nothing" "$BEFORE" "$(snapshot)"
	php '$_REQUEST["nonce"] = wp_create_nonce( "dragonwebhookmanager_ajax_nonce" );
		$_POST = array( "id" => $A[0], "dwmp_webhook_secret" => "verified-secret" );
		do_action( "dragonwebhookmanager_webhook_saved", (int) $A[0], array() );' "$ID_PRO" >/dev/null
	eq "pro: the saved action with the nonce and an administrator stores the secret" "$(b64 verified-secret)" "$(secret "$ID_PRO")"

	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_PRO" \
		"name=$MARK-pro" "trigger_event=post_published" "url=$RECEIVER/pro" "dwmp_webhook_secret=" "dwmp_remove_secret=1")"
	has "pro: the webhook is saved with Remove secret set" '200|{"success":true' "$R"
	eq "pro: Remove deletes the stored secret" "none" "$(secret "$ID_PRO")"
	eq "pro: a save without condition rows clears them" '[]' "$(meta "$ID_PRO" conditions)"

	# A webhook created over an ID that still carries settings starts clean.
	NEXT_ID="$(( ID_PRO + 1 ))"
	php '\DragonWebhookManagerPro\Pro_Meta::set( "webhook", (int) $A[0], "hmac_secret", "stale" ); \DragonWebhookManagerPro\Pro_Meta::set( "webhook", (int) $A[0], "secret", \DragonWebhookManagerPro\Crypto::encrypt( "stale-secret" ) );' "$NEXT_ID" >/dev/null
	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "name=$MARK-reused" "trigger_event=comment_approved" "url=$RECEIVER/reused")"
	eq "pro: the next webhook takes the planted ID" "$NEXT_ID" "$(saved_id "$R")"
	eq "pro: a created webhook drops the secret left under its ID" "none" "$(secret "$NEXT_ID")"
	eq "pro: a created webhook drops other settings left under its ID" 'null' "$(meta "$NEXT_ID" hmac_secret)"

	# Retries follow the stored setting.
	ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_PRO" >/dev/null
	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_FAIL" \
		"name=$MARK-fail" "trigger_event=post_published" "url=$RECEIVER/fail" "payload_template={\"title\":\"{{post_title}}\"}" "is_active=1" "dwmp_retry_enabled=1")"
	wp post create --post_type=post --post_status=publish --post_title="$MARK-post-4" --user=admin --porcelain >/dev/null
	eq "pro: a failed delivery with retries on schedules a retry" "yes" "$(php '$found = "no"; foreach ( (array) _get_cron_array() as $events ) { if ( isset( $events["dwmp_retry_webhook"] ) ) { $found = "yes"; } } echo $found;')"
	ORIG_LOG="$(php 'global $wpdb; echo (int) $wpdb->get_var( $wpdb->prepare( "SELECT id FROM {$wpdb->prefix}dwm_logs WHERE webhook_id = %d ORDER BY id DESC LIMIT 1", (int) $A[0] ) );' "$ID_FAIL")"
	php 'do_action( "dwmp_retry_webhook", (int) $A[0], (int) $A[1] );' "$ORIG_LOG" "$ID_FAIL" >/dev/null
	R="$(screen "$ADMIN_JAR" "$SCREEN&view=logs&webhook_id=$ID_FAIL")"
	eq "pro: only the first retry's row is labelled attempt 1" "1" "$(printf '%s' "$R" | grep -o 'Attempt 1 of 3' | wc -l | tr -d ' ')"
	hasnt "pro: no row is labelled attempt 2 after one retry" 'Attempt 2 of 3' "$R"
	php 'wp_unschedule_hook( "dwmp_retry_webhook" );' >/dev/null
	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" "id=$ID_FAIL" \
		"name=$MARK-fail" "trigger_event=post_published" "url=$RECEIVER/fail" "payload_template={\"title\":\"{{post_title}}\"}" "is_active=1")"
	wp post create --post_type=post --post_status=publish --post_title="$MARK-post-5" --user=admin --porcelain >/dev/null
	eq "pro: the second failing post was delivered" "1" "$(captures "$MARK/fail" "$MARK-post-5")"
	eq "pro: a failed delivery with retries off schedules none" "no" "$(php '$found = "no"; foreach ( (array) _get_cron_array() as $events ) { if ( isset( $events["dwmp_retry_webhook"] ) ) { $found = "yes"; } } echo $found;')"
	ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=$ID_FAIL" >/dev/null

	# Numbers in conditions compare as numbers.
	R="$(ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
		"name=$MARK-num" "trigger_event=post_published" "url=$RECEIVER/num" "payload_template={\"title\":\"{{post_title}}\"}" "is_active=1" \
		"dwmp_conditions[0][field]=post_title" "dwmp_conditions[0][operator]==" "dwmp_conditions[0][value]=100")"
	ID_NUM="$(saved_id "$R")"
	wp post create --post_type=post --post_status=publish --post_title="100.00" --post_name="$MARK-num-a" --user=admin --porcelain >/dev/null
	wp post create --post_type=post --post_status=publish --post_title="100.01" --post_name="$MARK-num-b" --user=admin --porcelain >/dev/null
	eq "pro: a title of 100.00 meets the condition equals 100" "1" "$(captures "$MARK/num" '"100.00"')"
	eq "pro: a title of 100.01 does not" "0" "$(captures "$MARK/num" '"100.01"')"
	php '$ids = get_posts( array( "post_type" => "post", "post_status" => "any", "numberposts" => 10, "fields" => "ids", "post_name__in" => array( $A[0], $A[1] ) ) ); foreach ( $ids as $id ) { wp_delete_post( $id, true ); }' "$MARK-num-a" "$MARK-num-b" >/dev/null
	ajax "$ADMIN_JAR" action=dragonwebhookmanager_toggle_webhook "nonce=$NONCE" "id=${ID_NUM:-0}" >/dev/null

	# Product Created from the product editor and from code.
	if wp plugin is-active woocommerce.latest-stable || wp plugin is-active woocommerce; then
		for trig in wc_product_created wc_product_updated; do
			ajax "$ADMIN_JAR" action=dragonwebhookmanager_save_webhook "nonce=$NONCE" \
				"name=$MARK-$trig" "trigger_event=$trig" "url=$RECEIVER/$trig" "payload_template={\"id\":\"p{{product_id}}p\"}" "is_active=1" >/dev/null
		done
		EDITOR_ID="$(php '$id = wp_insert_post( array( "post_type" => "product", "post_status" => "auto-draft", "post_title" => "Auto Draft" ) );
			wp_update_post( array( "ID" => $id, "post_status" => "publish", "post_title" => $A[0] ) );
			$product = wc_get_product( $id ); $product->set_regular_price( "5" ); $product->save();
			echo $id;' "$MARK-editor-product")"
		eq "pro: a product published from its auto-draft fires Product Created once" "1" "$(captures "$MARK/wc_product_created" "p${EDITOR_ID}p")"
		eq "pro: and no Product Updated for that save" "0" "$(captures "$MARK/wc_product_updated" "p${EDITOR_ID}p")"
		php '$product = wc_get_product( (int) $A[0] ); $product->set_regular_price( "6" ); $product->save();' "$EDITOR_ID" >/dev/null
		eq "pro: a later edit fires Product Updated" "1" "$(captures "$MARK/wc_product_updated" "p${EDITOR_ID}p")"
		eq "pro: and no second Product Created" "1" "$(captures "$MARK/wc_product_created" "p${EDITOR_ID}p")"
		# Editor path with an autosave in between: three separate requests.
		AUTO_ID="$(php 'echo wp_insert_post( array( "post_type" => "product", "post_status" => "auto-draft", "post_title" => "Auto Draft", "post_author" => get_current_user_id() ) );')"
		AUTO_STATUS="$(php 'define( "DOING_AUTOSAVE", true ); require_once ABSPATH . "wp-admin/includes/post.php"; wp_autosave( array( "post_id" => (int) $A[0], "post_type" => "product", "_wpnonce" => wp_create_nonce( "update-post_" . (int) $A[0] ), "post_title" => $A[1], "content" => "", "excerpt" => "" ) ); echo get_post_status( (int) $A[0] );' "$AUTO_ID" "$MARK-autosaved-product")"
		eq "pro: the autosave turns the auto-draft into a draft" "draft" "$AUTO_STATUS"
		eq "pro: the autosave fires no product trigger" "0" "$(( $(captures "$MARK/wc_product_created" "p${AUTO_ID}p") + $(captures "$MARK/wc_product_updated" "p${AUTO_ID}p") ))"
		php 'wp_update_post( array( "ID" => (int) $A[0], "post_status" => "publish" ) ); $product = wc_get_product( (int) $A[0] ); $product->set_regular_price( "7" ); $product->save();' "$AUTO_ID" >/dev/null
		eq "pro: publishing the autosaved product fires Product Created once" "1" "$(captures "$MARK/wc_product_created" "p${AUTO_ID}p")"
		eq "pro: and no Product Updated for that save" "0" "$(captures "$MARK/wc_product_updated" "p${AUTO_ID}p")"
		# A client that creates the product at auto-draft through WooCommerce and publishes it later.
		REST_ID="$(php '$product = new WC_Product_Simple(); $product->set_name( $A[0] ); $product->set_status( "auto-draft" ); echo $product->save();' "$MARK-rest-product")"
		php '$product = wc_get_product( (int) $A[0] ); $product->set_status( "publish" ); $product->save();' "$REST_ID" >/dev/null
		eq "pro: a product created at auto-draft through WooCommerce fires Product Created once" "1" "$(captures "$MARK/wc_product_created" "p${REST_ID}p")"
		eq "pro: publishing it later fires Product Updated" "1" "$(captures "$MARK/wc_product_updated" "p${REST_ID}p")"
		# Leaving auto-draft through wp_update_post() alone, then a real edit later.
		RAW_ID="$(php 'echo wp_insert_post( array( "post_type" => "product", "post_status" => "auto-draft", "post_title" => "Auto Draft" ) );')"
		php 'wp_update_post( array( "ID" => (int) $A[0], "post_status" => "publish", "post_title" => $A[1] ) );' "$RAW_ID" "$MARK-raw-product" >/dev/null
		php '$product = wc_get_product( (int) $A[0] ); $product->set_regular_price( "9" ); $product->save();' "$RAW_ID" >/dev/null
		eq "pro: a product published without a WooCommerce save reports its next edit as Product Updated" "1" "$(captures "$MARK/wc_product_updated" "p${RAW_ID}p")"
		eq "pro: and not as Product Created" "0" "$(captures "$MARK/wc_product_created" "p${RAW_ID}p")"
		# Deleting an autosaved product drops its created mark.
		DEL_ID="$(php 'echo wp_insert_post( array( "post_type" => "product", "post_status" => "auto-draft", "post_title" => "Auto Draft", "post_author" => get_current_user_id() ) );')"
		php 'define( "DOING_AUTOSAVE", true ); require_once ABSPATH . "wp-admin/includes/post.php"; wp_autosave( array( "post_id" => (int) $A[0], "post_type" => "product", "_wpnonce" => wp_create_nonce( "update-post_" . (int) $A[0] ), "post_title" => $A[1], "content" => "", "excerpt" => "" ) );' "$DEL_ID" "$MARK-deleted-product" >/dev/null
		eq "pro: an autosaved product carries a created mark" "1" "$(php 'echo (int) \DragonWebhookManagerPro\Pro_Meta::get( "product", (int) $A[0], "created_pending" );' "$DEL_ID")"
		php 'wp_delete_post( (int) $A[0], true );' "$DEL_ID" >/dev/null
		eq "pro: deleting it drops the mark" "0" "$(php 'echo (int) \DragonWebhookManagerPro\Pro_Meta::get( "product", (int) $A[0], "created_pending" );' "$DEL_ID")"
		CODE_ID="$(php '$product = new WC_Product_Simple(); $product->set_name( $A[0] ); $product->set_status( "publish" ); echo $product->save();' "$MARK-code-product")"
		eq "pro: a product created in code fires Product Created once" "1" "$(captures "$MARK/wc_product_created" "p${CODE_ID}p")"
		eq "pro: and no Product Updated" "0" "$(captures "$MARK/wc_product_updated" "p${CODE_ID}p")"
		php 'foreach ( array_map( "intval", $A ) as $id ) { $p = wc_get_product( $id ); if ( $p ) { $p->delete( true ); } }' "$EDITOR_ID" "$CODE_ID" "$AUTO_ID" "$REST_ID" "$RAW_ID" >/dev/null
	fi
fi

# --- no PHP notices from this plugin ---------------------------------------------------

NEW_LOG="$(wp eval "\$f = WP_CONTENT_DIR . '/debug.log'; if ( is_readable( \$f ) ) { \$h = fopen( \$f, 'r' ); fseek( \$h, $LOG_START ); echo stream_get_contents( \$h ); }" | grep -F '/plugins/dragon-webhook-manager' || true)"
eq "debug.log: nothing new names this plugin" "" "$NEW_LOG"

TOTAL=$(( PASS + FAIL ))
echo "$PASS/$TOTAL passed"
[ "$FAIL" -eq 0 ]
