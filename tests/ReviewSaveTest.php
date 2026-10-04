<?php
/**
 * Saving a webhook: an edit of a webhook that no longer exists is refused
 * and add-ons are not told about it.
 *
 * @package DragonWebhookManager
 */

namespace DragonWebhookManager\Tests;

use DragonWebhookManager\Ajax;
use DragonWebhookManager\Logger;
use DragonWebhookManager\Payload;
use PHPUnit\Framework\TestCase;

/**
 * Tests for Ajax::handle_save_webhook().
 */
final class ReviewSaveTest extends TestCase {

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
		$_POST    = array();
		$_REQUEST = array( 'nonce' => 'valid-dragonwebhookmanager_ajax_nonce' );

		$this->webhook = new Recording_Webhook();
		$this->ajax    = new Ajax( $this->webhook, new Logger(), new Payload() );
	}

	protected function tearDown(): void {
		$_POST    = array();
		$_REQUEST = array();
	}

	private function call( string $handler ): \Dragon_Test_Json_Response {
		try {
			$this->ajax->$handler();
		} catch ( \Dragon_Test_Json_Response $response ) {
			return $response;
		}
		$this->fail( $handler . ' returned without sending a JSON response' );
	}

	private function saved_actions(): array {
		return array_values(
			array_filter(
				$GLOBALS['dragonwebhookmanager_test_actions'],
				static fn( array $action ): bool => 'dragonwebhookmanager_webhook_saved' === $action[0]
			)
		);
	}

	private function save( array $fields ): \Dragon_Test_Json_Response {
		$_POST = $fields + array(
			'name'          => 'Hook',
			'trigger_event' => 'post_published',
			'url'           => 'https://93.184.216.34/hook',
		);
		return $this->call( 'handle_save_webhook' );
	}

	public function test_saving_a_webhook_that_no_longer_exists_is_refused(): void {
		$response = $this->save( array( 'id' => '41' ) );

		$this->assertFalse( $response->success );
		$this->assertSame( 'Webhook not found. It may have been deleted.', $response->data['message'] );
		$this->assertSame( array(), $this->db->rows['wp_dwm_webhooks'] ?? array() );
		$this->assertSame( array(), $this->saved_actions(), 'add-ons are not told about a save that did not happen' );
	}

	public function test_saving_an_existing_webhook_still_works(): void {
		$id = (int) $this->save( array() )->data['webhook_id'];

		$response = $this->save(
			array(
				'id'   => (string) $id,
				'name' => 'Renamed',
			)
		);

		$this->assertTrue( $response->success );
		$this->assertSame( $id, $response->data['webhook_id'] );
		$this->assertSame( 'Renamed', $this->db->rows['wp_dwm_webhooks'][0]['name'] );
		$this->assertCount( 2, $this->saved_actions() );
	}






}
