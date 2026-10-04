<?php
/**
 * Comment Approved also fires for a comment that is approved the moment it
 * arrives, exactly once per comment.
 *
 * @package DragonWebhookManager
 */

namespace DragonWebhookManager\Tests;

use DragonWebhookManager\Logger;
use DragonWebhookManager\Payload;
use DragonWebhookManager\Triggers;
use DragonWebhookManager\Webhook;
use PHPUnit\Framework\TestCase;

require_once __DIR__ . '/../includes/class-payload.php';
require_once __DIR__ . '/../includes/class-triggers.php';

/**
 * Tests for the comment handlers in Triggers.
 */
final class ReviewTriggersTest extends TestCase {

	private Webhook $webhook;

	private Triggers $triggers;

	protected function setUp(): void {
		$GLOBALS['wpdb']                              = new FakeWpdb();
		$GLOBALS['dragonwebhookmanager_test_filters'] = array();
		$GLOBALS['dragonwebhookmanager_test_options'] = array( 'blogname' => 'Shop' );

		$this->webhook = new class() extends Webhook {
			/**
			 * Deliveries as "event|payload".
			 *
			 * @var array<int, string>
			 */
			public array $sent = array();

			public function get_by_trigger( string $trigger_event ): array {
				return array(
					array(
						'id'               => 1,
						'trigger_event'    => $trigger_event,
						'url'              => 'https://93.184.216.34/hook',
						'method'           => 'POST',
						'headers'          => '{}',
						'payload_template' => '{{comment_id}}:',
					),
				);
			}

			public function deliver( array $webhook, string $payload ): array {
				$this->sent[] = $webhook['trigger_event'] . '|' . $payload;
				return array(
					'success'       => true,
					'response_code' => 200,
					'response_body' => 'ok',
					'duration_ms'   => 1,
					'error_message' => '',
				);
			}
		};

		$this->triggers = new Triggers( $this->webhook, new Payload(), new Logger() );
	}

	protected function tearDown(): void {
		$GLOBALS['dragonwebhookmanager_test_filters'] = array();
	}

	private function comment( int $id, string $approved, string $type = 'comment' ): \WP_Comment {
		return new \WP_Comment(
			(object) array(
				'comment_ID'       => (string) $id,
				'comment_post_ID'  => '0',
				'comment_approved' => $approved,
				'comment_type'     => $type,
			)
		);
	}


	private function events(): array {
		return array_map( static fn( string $sent ): string => explode( '|', $sent )[0], $this->webhook->sent );
	}

	public function test_a_comment_approved_on_arrival_fires_comment_approved_once(): void {
		$comment = $this->comment( 5, '1' );

		$this->triggers->handle_comment_submitted( 5, $comment );

		$this->assertSame( array( 'comment_submitted', 'comment_approved' ), $this->events() );
	}

	/**
	 * @return array<string, array{0: string}>
	 */
	public static function unapproved_states(): array {
		return array(
			'held for moderation' => array( '0' ),
			'spam'                => array( 'spam' ),
			'trash'               => array( 'trash' ),
		);
	}

	/**
	 * @dataProvider unapproved_states
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'unapproved_states' )]
	public function test_a_comment_that_arrives_unapproved_fires_only_comment_submitted( string $state ): void {
		$this->triggers->handle_comment_submitted( 5, $this->comment( 5, $state ) );

		$this->assertSame( array( 'comment_submitted' ), $this->events() );
	}

	public function test_a_held_comment_fires_comment_approved_when_a_moderator_approves_it(): void {
		$comment = $this->comment( 5, '0' );
		$this->triggers->handle_comment_submitted( 5, $comment );

		$comment->comment_approved = '1';
		$this->triggers->handle_comment_transition( 'approved', 'unapproved', $comment );

		$this->assertSame( array( 'comment_submitted', 'comment_approved' ), $this->events() );
	}

	public function test_approval_on_arrival_followed_by_a_transition_in_the_same_request_fires_once(): void {
		$comment = $this->comment( 5, '1' );

		$this->triggers->handle_comment_submitted( 5, $comment );
		$this->triggers->handle_comment_transition( 'approved', 'unapproved', $comment );
		$this->triggers->handle_comment_transition( 'approved', 'spam', $comment );

		$this->assertSame( array( 'comment_submitted', 'comment_approved' ), $this->events() );
	}

	public function test_each_comment_approved_on_arrival_fires_its_own_event(): void {
		$this->triggers->handle_comment_submitted( 5, $this->comment( 5, '1' ) );
		$this->triggers->handle_comment_submitted( 6, $this->comment( 6, '1' ) );

		$this->assertSame(
			array( 'comment_submitted|5:', 'comment_approved|5:', 'comment_submitted|6:', 'comment_approved|6:' ),
			$this->webhook->sent
		);
	}

	public function test_approval_on_arrival_honours_the_comment_type_filter_per_trigger(): void {
		add_filter(
			'dragonwebhookmanager_comment_types',
			static fn( array $types, string $trigger_event ): array => 'comment_approved' === $trigger_event ? array( 'review' ) : array( 'comment' ),
			10,
			2
		);

		$this->triggers->handle_comment_submitted( 5, $this->comment( 5, '1', 'comment' ) );
		$this->triggers->handle_comment_submitted( 6, $this->comment( 6, '1', 'review' ) );
		$this->triggers->handle_comment_submitted( 7, $this->comment( 7, '1', 'order_note' ) );

		$this->assertSame( array( 'comment_submitted|5:', 'comment_approved|6:' ), $this->webhook->sent );
	}










}
