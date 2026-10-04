<?php
/**
 * Delivery logs: the row handed to the details modal survives the HTML
 * attribute it travels in, and pages are ordered so no row can repeat or go
 * missing.
 *
 * @package DragonWebhookManager
 */

namespace DragonWebhookManager\Tests;

use DragonWebhookManager\Admin;
use DragonWebhookManager\Logger;
use PHPUnit\Framework\TestCase;

/**
 * Tests for Admin::log_attribute() and Logger::get_logs().
 */
final class ReviewLogsTest extends TestCase {

	private FakeWpdb $db;

	protected function setUp(): void {
		$this->db                                     = new FakeWpdb();
		$GLOBALS['wpdb']                              = $this->db;
		$GLOBALS['dragonwebhookmanager_test_options'] = array();
		$GLOBALS['dragonwebhookmanager_test_filters'] = array();
	}

	/**
	 * What a browser hands to JSON.parse() after reading the attribute:
	 * esc_attr() never double-encodes, and the browser decodes every entity.
	 */
	private static function through_an_attribute( string $json ): string {
		$escaped = htmlspecialchars( $json, ENT_QUOTES, 'UTF-8', false );
		return html_entity_decode( $escaped, ENT_QUOTES | ENT_HTML5, 'UTF-8' );
	}

	/**
	 * @return array<string, array{0: string}>
	 */
	public static function awkward_text(): array {
		return array(
			'entity for a quote'       => array( 'Nice post&quot;,&quot;request_method&quot;:&quot;DELETE&quot;,&quot;x&quot;:&quot;' ),
			'numeric entities'         => array( 'a&#34;b&#x22;c&#10;d&#92;e' ),
			'site title with quotes'   => array( 'Bob&#039;s &quot;Best&quot; Shop' ),
			'html error page'          => array( '<html><body class="error">&quot;Bad&quot; &amp; gone</body></html>' ),
			'plain quotes and slashes' => array( "it's \"quoted\" \\ and / done" ),
			'ampersands'               => array( 'a=1&b=2&amp;c=3' ),
			'multibyte'                => array( 'Zoë 日本語 🐉' ),
		);
	}

	/**
	 * @dataProvider awkward_text
	 */
	#[\PHPUnit\Framework\Attributes\DataProvider( 'awkward_text' )]
	public function test_a_log_row_survives_the_data_attribute( string $text ): void {
		$log = array(
			'id'             => '7',
			'request_url'    => 'https://hooks.example.test/in',
			'request_method' => 'POST',
			'request_body'   => '{"text": "' . $text . '"}',
			'response_body'  => $text,
			'error_message'  => $text,
		);

		$json = Admin::log_attribute( $log );

		$this->assertStringNotContainsString( '&', $json );
		$this->assertStringNotContainsString( '<', $json );
		$this->assertStringNotContainsString( "'", $json );
		$this->assertSame( $log, json_decode( self::through_an_attribute( $json ), true ) );
	}





	public function test_log_pages_are_ordered_by_time_then_id(): void {
		$logger = new Logger();

		$logger->get_logs( 100, 0 );
		$logger->get_logs( 100, 100, 5 );

		$queries = array_column( $this->db->queries, 'q' );
		$this->assertCount( 2, $queries );
		foreach ( $queries as $query ) {
			$this->assertMatchesRegularExpression( '/ORDER BY l\.created_at DESC, l\.id DESC\s+LIMIT %d OFFSET %d$/', $query );
		}
	}
}
