<?php
/**
 * Uninstall keeps every table and option unless the opt-in is a clear yes.
 *
 * @package DragonWebhookManager
 */

// phpcs:disable Universal.Namespaces.DisallowCurlyBraceSyntax, Universal.Namespaces.OneDeclarationPerFile, Universal.Files.SeparateFunctionsFromOO.Mixed, Generic.Files.OneObjectStructurePerFile.MultipleFound

namespace {

	$GLOBALS['dragonwebhookmanager_test_cleared_hooks'] = array();

	if ( ! function_exists( 'wp_clear_scheduled_hook' ) ) {
		/**
		 * Core: the number of events unscheduled.
		 *
		 * @param string $hook     Hook.
		 * @param array  $args     Arguments.
		 * @param bool   $wp_error Whether to return a WP_Error on failure.
		 * @return int
		 */
		function wp_clear_scheduled_hook( $hook, $args = array(), $wp_error = false ) {
			unset( $args, $wp_error );
			$GLOBALS['dragonwebhookmanager_test_cleared_hooks'][] = $hook;

			return 0;
		}
	}
}

namespace DragonWebhookManager\Tests {

use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

/**
 * $wpdb double that also names the options table.
 */
final class UninstallWpdb extends FakeWpdb {

	public string $options = 'wp_options';
}

/**
 * Tests for uninstall.php.
 */
final class UninstallOptInTest extends TestCase {

	private UninstallWpdb $db;

	protected function setUp(): void {
		if ( ! defined( 'WP_UNINSTALL_PLUGIN' ) ) {
			define( 'WP_UNINSTALL_PLUGIN', 'dragon-webhook-manager/dragon-webhook-manager.php' );
		}
		$this->db                                           = new UninstallWpdb();
		$GLOBALS['wpdb']                                    = $this->db;
		$GLOBALS['dragonwebhookmanager_test_options']       = array();
		$GLOBALS['dragonwebhookmanager_test_cleared_hooks'] = array();
	}

	protected function tearDown(): void {
		$GLOBALS['dragonwebhookmanager_test_options']       = array();
		$GLOBALS['dragonwebhookmanager_test_cleared_hooks'] = array();
	}

	/**
	 * Tables dropped, by name.
	 *
	 * @return string[]
	 */
	private function dropped(): array {
		$tables = array();
		foreach ( $this->db->queries as $query ) {
			if ( str_starts_with( $query['q'], 'DROP TABLE' ) ) {
				$tables[] = $query['a'][0];
			}
		}
		return $tables;
	}

	/**
	 * Number of queries that delete rows from the options table.
	 */
	private function option_deletes(): int {
		$n = 0;
		foreach ( $this->db->queries as $query ) {
			$n += str_starts_with( $query['q'], 'DELETE FROM wp_options' ) ? 1 : 0;
		}
		return $n;
	}

	/**
	 * Stored opt-in values and whether each one is a clear yes.
	 *
	 * @return array<string,array{0:mixed,1:bool}>
	 */
	public static function opt_in_values(): array {
		return array(
			'true'            => array( true, true ),
			'integer 1'       => array( 1, true ),
			'string 1'        => array( '1', true ),
			'word true'       => array( 'true', true ),
			'upper-case TRUE' => array( 'TRUE', true ),
			'padded yes'      => array( ' yes ', true ),
			'word on'         => array( 'on', true ),
			'false'           => array( false, false ),
			'integer 0'       => array( 0, false ),
			'empty string'    => array( '', false ),
			'string 0'        => array( '0', false ),
			'word false'      => array( 'false', false ),
			'word no'         => array( 'no', false ),
			'word off'        => array( 'off', false ),
			'capitalised No'  => array( 'No', false ),
			'another word'    => array( 'random', false ),
			'null'            => array( null, false ),
			'an empty array'  => array( array(), false ),
			'integer 2'       => array( 2, false ),
		);
	}

	/**
	 * @param mixed $value   Stored opt-in value.
	 * @param bool  $deletes Whether the data goes.
	 */
	#[DataProvider( 'opt_in_values' )]
	public function test_only_a_clear_yes_counts_as_the_opt_in( $value, bool $deletes ): void {
		$GLOBALS['dragonwebhookmanager_test_options'] = array( 'dragonwebhookmanager_delete_data_on_uninstall' => $value );

		include __DIR__ . '/../uninstall.php';

		if ( $deletes ) {
			$this->assertSame( array( 'wp_dwm_webhooks', 'wp_dwm_logs' ), $this->dropped() );
			$this->assertSame( 3, $this->option_deletes() );
			$this->assertSame( array( 'dragonwebhookmanager_cleanup_logs', 'dwm_cleanup_logs' ), $GLOBALS['dragonwebhookmanager_test_cleared_hooks'] );
			return;
		}

		$this->assertSame( array(), $this->db->queries );
		$this->assertSame( array(), $GLOBALS['dragonwebhookmanager_test_cleared_hooks'] );
	}

	public function test_a_missing_opt_in_keeps_everything(): void {
		include __DIR__ . '/../uninstall.php';

		$this->assertSame( array(), $this->db->queries );
		$this->assertSame( array(), $GLOBALS['dragonwebhookmanager_test_cleared_hooks'] );
	}
}
}
