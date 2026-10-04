<?php
/**
 * Every AJAX handler refuses a request without the nonce or the capability
 * before it writes or sends anything, and the save and test handlers keep
 * header values, payload templates and URLs byte for byte.
 *
 * @package DragonWebhookManager
 */

namespace DragonWebhookManager\Tests;

use DragonWebhookManager\Ajax;
use DragonWebhookManager\Logger;
use DragonWebhookManager\Payload;
use PHPUnit\Framework\TestCase;

/**
 * Tests for the request reads in Ajax.
 */
final class WporgScanAjaxTest extends TestCase {

	private const NONCE = 'valid-dragonwebhookmanager_ajax_nonce';

	private FakeWpdb $db;

	private Recording_Webhook $webhook;

	private Ajax $ajax;

	protected function setUp(): void {
		$this->db                                     = new FakeWpdb();
		$GLOBALS['wpdb']                              = $this->db;
		$GLOBALS['dragonwebhookmanager_test_options'] = array( 'blogname' => 'Shop' );
		$GLOBALS['dragonwebhookmanager_test_filters'] = array();
		$GLOBALS['dragonwebhookmanager_test_actions'] = array();
		$GLOBALS['dragonwebhookmanager_test_can']     = true;
		$_POST                                        = array();
		$_REQUEST                                     = array( 'nonce' => self::NONCE );

		$this->webhook = new Recording_Webhook();
		$this->ajax    = new Ajax( $this->webhook, new Logger(), new Payload() );
	}

	protected function tearDown(): void {
		$GLOBALS['dragonwebhookmanager_test_can'] = true;
		$_POST                                    = array();
		$_REQUEST                                 = array();
	}

	/**
	 * Run a handler and return the JSON response it ended with.
	 */
	private function call( string $handler ): \Dragon_Test_Json_Response {
		try {
			$this->ajax->$handler();
		} catch ( \Dragon_Test_Json_Response $response ) {
			return $response;
		}
		$this->fail( $handler . ' returned without sending a JSON response' );
	}

	/**
	 * Plugin actions fired so far, leaving out core's own nonce announcement.
	 *
	 * @return array<int, array>
	 */
	private function fired(): array {
		return array_values(
			array_filter(
				$GLOBALS['dragonwebhookmanager_test_actions'],
				static fn( array $action ): bool => 'check_ajax_referer' !== $action[0]
			)
		);
	}

	/**
	 * A saved webhook and one failed delivery log for it.
	 *
	 * @return array{0: int, 1: int} Webhook ID and log ID.
	 */
	private function seed(): array {
		$this->db->insert(
			'wp_dwm_webhooks',
			array(
				'name'             => 'Saved',
				'trigger_event'    => 'post_published',
				'url'              => 'https://93.184.216.34/saved',
				'method'           => 'POST',
				'headers'          => '{"X-Saved":"1"}',
				'payload_template' => '{"saved":true}',
				'is_active'        => 1,
			)
		);
		$webhook_id = $this->db->insert_id;

		$this->db->insert(
			'wp_dwm_logs',
			array(
				'webhook_id'   => $webhook_id,
				'status'       => 'failed',
				'request_body' => '{"saved":true}',
			)
		);

		return array( $webhook_id, $this->db->insert_id );
	}

	/**
	 * The fields each handler is posted, given the seeded IDs.
	 *
	 * @return array<string, array{0: string}>
	 */
	public static function handlers(): array {
		return array(
			'save'   => array( 'handle_save_webhook' ),
			'delete' => array( 'handle_delete_webhook' ),
			'toggle' => array( 'handle_toggle_webhook' ),
			'test'   => array( 'handle_test_webhook' ),
			'retry'  => array( 'handle_retry_delivery' ),
			'clear'  => array( 'handle_clear_logs' ),
		);
	}

	private function post_for( string $handler, int $webhook_id, int $log_id ): array {
		switch ( $handler ) {
			case 'handle_save_webhook':
				return array(
					'id'            => (string) $webhook_id,
					'name'          => 'Changed',
					'trigger_event' => 'post_updated',
					'url'           => 'https://example.test/changed',
				);
			case 'handle_retry_delivery':
				return array( 'log_id' => (string) $log_id );
			case 'handle_clear_logs':
				return array();
			default:
				return array( 'id' => (string) $webhook_id );
		}
	}

	/**
	 * @dataProvider handlers
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'handlers' )]
	public function test_a_request_without_a_nonce_ends_before_anything_changes( string $handler ): void {
		list( $webhook_id, $log_id ) = $this->seed();
		$before                      = $this->db->rows;
		$_POST                       = $this->post_for( $handler, $webhook_id, $log_id );
		$_REQUEST                    = array();

		try {
			$this->ajax->$handler();
			$this->fail( $handler . ' carried on without a nonce' );
		} catch ( \Dragon_Test_Die $die ) {
			$this->assertSame( '-1', $die->getMessage() );
			$this->assertSame( 403, $die->status );
		}

		$this->assertSame( $before, $this->db->rows );
		$this->assertSame( array(), $this->webhook->sent );
		$this->assertSame( array(), $this->fired() );
	}

	/**
	 * @dataProvider handlers
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'handlers' )]
	public function test_a_request_with_another_nonce_ends_before_anything_changes( string $handler ): void {
		list( $webhook_id, $log_id ) = $this->seed();
		$before                      = $this->db->rows;
		$_POST                       = $this->post_for( $handler, $webhook_id, $log_id );

		foreach ( array( 'valid-some_other_action', 'nope', array( self::NONCE ) ) as $nonce ) {
			$_REQUEST = array( 'nonce' => $nonce );

			try {
				$this->ajax->$handler();
				$this->fail( $handler . ' carried on with the wrong nonce' );
			} catch ( \Dragon_Test_Die $die ) {
				$this->assertSame( 403, $die->status );
			}
		}

		$this->assertSame( $before, $this->db->rows );
		$this->assertSame( array(), $this->webhook->sent );
		$this->assertSame( array(), $this->fired() );
	}

	/**
	 * @dataProvider handlers
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'handlers' )]
	public function test_a_user_without_the_capability_is_refused_and_nothing_changes( string $handler ): void {
		list( $webhook_id, $log_id )              = $this->seed();
		$before                                   = $this->db->rows;
		$_POST                                    = $this->post_for( $handler, $webhook_id, $log_id );
		$GLOBALS['dragonwebhookmanager_test_can'] = false;

		$response = $this->call( $handler );

		$this->assertFalse( $response->success );
		$this->assertSame( 'Permission denied.', $response->data['message'] );
		$this->assertSame( $before, $this->db->rows );
		$this->assertSame( array(), $this->webhook->sent );
		$this->assertSame( array(), $this->fired() );
	}

	public function test_a_valid_save_stores_the_fields_and_announces_the_webhook(): void {
		$_POST = array(
			'name'             => 'Hook',
			'description'      => "First line\nSecond line",
			'trigger_event'    => 'post_published',
			'url'              => 'https://example.test/hook?a=1&b=2',
			'method'           => 'PATCH',
			'headers'          => "X-One: 1\nX-Two: 2",
			'payload_template' => '{"a":1}',
			'is_active'        => '1',
		);

		$response = $this->call( 'handle_save_webhook' );

		$this->assertTrue( $response->success );
		$row = $this->db->rows['wp_dwm_webhooks'][0];
		$this->assertSame( 'Hook', $row['name'] );
		$this->assertSame( "First line\nSecond line", $row['description'] );
		$this->assertSame( 'post_published', $row['trigger_event'] );
		$this->assertSame( 'https://example.test/hook?a=1&b=2', $row['url'] );
		$this->assertSame( 'PATCH', $row['method'] );
		$this->assertSame( '{"X-One":"1","X-Two":"2"}', $row['headers'] );
		$this->assertSame( '{"a":1}', $row['payload_template'] );
		$this->assertSame( 1, $row['is_active'] );
		$this->assertSame( 'dragonwebhookmanager_webhook_saved', $this->fired()[0][0] );
		$this->assertSame( $response->data['webhook_id'], $this->fired()[0][1] );
	}

	/**
	 * @return array<string, array{0: string}>
	 */
	public static function templates(): array {
		return array(
			'percent octets and plus' => array( '{"q":"a%20b+c%2Fd","pct":"100%"}' ),
			'markup'                  => array( '{"html":"<p>Hello <b>{{post_title}}</b></p>","lt":"1 < 2","open":"<unclosed"}' ),
			'brackets and ampersand'  => array( '{"list":[1,2,[3]],"q":"a&b=c[]"}' ),
			'multibyte'               => array( '{"name":"Zoë 日本語 🐉"}' ),
			'quotes and backslashes'  => array( '{"s":"it\'s \"quoted\"","path":"C:\\\\dir\\\\file","nl":"a\nb"}' ),
			'crlf and tabs'           => array( "{\r\n\t\"a\": 1,\r\n\t\"b\": \"x\ty\"\r\n}" ),
			'surrounding whitespace'  => array( "  \n{\"a\":1}\n  " ),
			'not json at all'         => array( 'plain text with {{post_title}} & <tags> %7B' ),
		);
	}

	/**
	 * @dataProvider templates
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'templates' )]
	public function test_save_stores_the_payload_template_byte_for_byte( string $template ): void {
		$_POST = wp_slash(
			array(
				'name'             => 'Hook',
				'trigger_event'    => 'post_published',
				'url'              => 'https://example.test/hook',
				'payload_template' => $template,
			)
		);

		$this->assertTrue( $this->call( 'handle_save_webhook' )->success );

		$this->assertSame( $template, $this->db->rows['wp_dwm_webhooks'][0]['payload_template'] );
	}

	/**
	 * @dataProvider templates
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'templates' )]
	public function test_test_sends_the_unsaved_payload_template_byte_for_byte( string $template ): void {
		$_POST = wp_slash(
			array(
				'url'              => 'https://93.184.216.34/hook',
				'trigger_event'    => 'post_published',
				'payload_template' => $template,
			)
		);

		$this->call( 'handle_test_webhook' );

		$this->assertSame( $template, $this->webhook->sent[0][0]['payload_template'] );
	}

	/**
	 * Header text as the textarea posts it, and the headers it must become.
	 *
	 * @return array{0: string, 1: array<string, string>}
	 */
	private static function header_fixture(): array {
		return array(
			"Authorization: Bearer ab%2Fcd+ef==\r\n"
			. "X-Markup: <b>bold</b> & <unclosed\r\n"
			. "X-Query: a=1&b[]=2&c=%20\r\n"
			. "X-Quotes: it's \"quoted\" \\ back\\\\slash\r\n"
			. "X-Multibyte: Zoë 日本語\r\n"
			. "X-Colons: a:b:c\r\n"
			. "X-Tab: a\tb\r\n"
			. "X-Padded:    spaced out   \r\n"
			. "Bad Name: dropped\r\n"
			. 'no colon here',
			array(
				'Authorization' => 'Bearer ab%2Fcd+ef==',
				'X-Markup'      => '<b>bold</b> & <unclosed',
				'X-Query'       => 'a=1&b[]=2&c=%20',
				'X-Quotes'      => "it's \"quoted\" \\ back\\\\slash",
				'X-Multibyte'   => 'Zoë 日本語',
				'X-Colons'      => 'a:b:c',
				'X-Tab'         => 'ab',
				'X-Padded'      => 'spaced out',
			),
		);
	}

	public function test_save_keeps_every_header_value_byte_for_byte(): void {
		list( $text, $expected ) = self::header_fixture();
		$_POST                   = wp_slash(
			array(
				'name'          => 'Hook',
				'trigger_event' => 'post_published',
				'url'           => 'https://example.test/hook',
				'headers'       => $text,
			)
		);

		$this->assertTrue( $this->call( 'handle_save_webhook' )->success );

		$this->assertSame( $expected, json_decode( $this->db->rows['wp_dwm_webhooks'][0]['headers'], true ) );
	}

	public function test_test_sends_every_unsaved_header_value_byte_for_byte(): void {
		list( $text, $expected ) = self::header_fixture();
		$_POST                   = wp_slash(
			array(
				'url'           => 'https://93.184.216.34/hook',
				'trigger_event' => 'post_published',
				'headers'       => $text,
			)
		);

		$this->call( 'handle_test_webhook' );

		$sent = json_decode( $this->webhook->sent[0][0]['headers'], true );
		$this->assertSame( $expected, array_intersect_key( $sent, $expected ) );
	}

	/**
	 * @return array<string, array{0: string}>
	 */
	public static function urls(): array {
		return array(
			'query string'           => array( 'https://example.test/hook?a=1&b%5B%5D=2&c=d+e' ),
			'percent octets'         => array( 'https://example.test/a%20b/c%2Fd?q=%E2%9C%93' ),
			'credentials and a port' => array( 'https://user:p%40ss@example.test:8443/in' ),
			'fragment'               => array( 'https://example.test/hook#part' ),
		);
	}

	/**
	 * @dataProvider urls
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'urls' )]
	public function test_save_and_test_keep_the_url_byte_for_byte( string $url ): void {
		$_POST = wp_slash(
			array(
				'name'          => 'Hook',
				'trigger_event' => 'post_published',
				'url'           => $url,
			)
		);

		$this->assertTrue( $this->call( 'handle_save_webhook' )->success );
		$this->assertSame( $url, $this->db->rows['wp_dwm_webhooks'][0]['url'] );

		$this->call( 'handle_test_webhook' );
		$this->assertSame( $url, $this->webhook->sent[0][0]['url'] );
	}

	public function test_test_trims_the_url_and_reports_a_refused_one_as_unusable(): void {
		$_POST = array(
			'url'           => "  https://93.184.216.34/hook \n",
			'trigger_event' => 'post_published',
		);
		$this->call( 'handle_test_webhook' );
		$this->assertSame( 'https://93.184.216.34/hook', $this->webhook->sent[0][0]['url'] );

		$this->webhook->sent = array();
		$_POST               = array( 'url' => 'ftp://example.test/file' );
		$response            = $this->call( 'handle_test_webhook' );
		$this->assertFalse( $response->success );
		$this->assertSame( 'That URL could not be used. Enter a full https:// address.', $response->data['message'] );
		$this->assertSame( array(), $this->webhook->sent );

		$_POST    = array( 'url' => '   ' );
		$response = $this->call( 'handle_test_webhook' );
		$this->assertFalse( $response->success );
		$this->assertSame( 'URL is required.', $response->data['message'] );
		$this->assertSame( array(), $this->webhook->sent );
	}

	/**
	 * @return array<string, array{0: mixed, 1: string}>
	 */
	public static function methods(): array {
		return array(
			'post'             => array( 'POST', 'POST' ),
			'put'              => array( 'PUT', 'PUT' ),
			'patch lower case' => array( 'patch', 'PATCH' ),
			'padded'           => array( ' put ', 'PUT' ),
			'unknown'          => array( 'DELETE', 'POST' ),
			'empty'            => array( '', 'POST' ),
			'array'            => array( array( 'PUT' ), 'POST' ),
		);
	}

	/**
	 * @dataProvider methods
	 * @param mixed $posted Posted method field.
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'methods' )]
	public function test_save_and_test_read_the_method( $posted, string $expected ): void {
		$_POST = array(
			'name'          => 'Hook',
			'trigger_event' => 'post_published',
			'url'           => 'https://93.184.216.34/hook',
			'method'        => $posted,
		);

		$this->assertTrue( $this->call( 'handle_save_webhook' )->success );
		$this->assertSame( $expected, $this->db->rows['wp_dwm_webhooks'][0]['method'] );

		$this->call( 'handle_test_webhook' );
		$this->assertSame( $expected, $this->webhook->sent[0][0]['method'] );
	}

	public function test_a_missing_method_defaults_to_post(): void {
		$_POST = array(
			'name'          => 'Hook',
			'trigger_event' => 'post_published',
			'url'           => 'https://93.184.216.34/hook',
		);

		$this->call( 'handle_save_webhook' );
		$this->assertSame( 'POST', $this->db->rows['wp_dwm_webhooks'][0]['method'] );

		$this->call( 'handle_test_webhook' );
		$this->assertSame( 'POST', $this->webhook->sent[0][0]['method'] );
	}

	public function test_save_treats_array_fields_as_empty(): void {
		$_POST = array(
			'name'             => 'Hook',
			'trigger_event'    => 'post_published',
			'url'              => 'https://example.test/hook',
			'headers'          => array( 'X-A: 1' ),
			'payload_template' => array( '{"a":1}' ),
		);

		$this->assertTrue( $this->call( 'handle_save_webhook' )->success );

		$row = $this->db->rows['wp_dwm_webhooks'][0];
		$this->assertSame( '[]', $row['headers'] );
		$this->assertSame( '', $row['payload_template'] );
	}

	public function test_test_treats_array_fields_as_empty(): void {
		$_POST = array(
			'url'              => 'https://93.184.216.34/hook',
			'trigger_event'    => 'post_published',
			'headers'          => array( 'X-A: 1' ),
			'payload_template' => array( '{"a":1}' ),
		);

		$this->assertTrue( $this->call( 'handle_test_webhook' )->success );
		$this->assertSame( '', $this->webhook->sent[0][0]['payload_template'] );
		$this->assertArrayNotHasKey( 'X-A', (array) json_decode( $this->webhook->sent[0][0]['headers'], true ) );

		$this->webhook->sent = array();
		$_POST               = array( 'url' => array( 'https://93.184.216.34/hook' ) );
		$response            = $this->call( 'handle_test_webhook' );
		$this->assertFalse( $response->success );
		$this->assertSame( 'URL is required.', $response->data['message'] );
		$this->assertSame( array(), $this->webhook->sent );
	}

	public function test_missing_template_defaults_stay_as_they_were(): void {
		$_POST = array(
			'name'          => 'Hook',
			'trigger_event' => 'post_published',
			'url'           => 'https://93.184.216.34/hook',
		);

		$this->call( 'handle_save_webhook' );
		$this->assertSame( '', $this->db->rows['wp_dwm_webhooks'][0]['payload_template'] );
		$this->assertSame( '[]', $this->db->rows['wp_dwm_webhooks'][0]['headers'] );

		$this->call( 'handle_test_webhook' );
		$this->assertSame( '{}', $this->webhook->sent[0][0]['payload_template'] );
	}
}
