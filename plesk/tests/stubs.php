<?php
// Small stand-ins for the Plesk SDK classes the extension uses (github.com/plesk/pm-api-stubs). Tests only.

class pm_Client
{
    public $admin = true;
    public function isAdmin() { return $this->admin; }
    public function getLogin() { return $this->admin ? 'admin' : 'customer1'; }
}

class pm_Session
{
    public static $client;
    public static function isExist() { return self::$client !== null; }
    public static function getClient() { return self::$client; }
}

class pm_Log
{
    public static $lines = [];
    public static function err($message) { self::$lines[] = $message; }
    public static function warn($message) { self::$lines[] = $message; }
    public static function info($message) { self::$lines[] = $message; }
}

class pm_ActionLog
{
    public static $events = [];
    public static function submit($action, $id = null, $old = [], $new = []) { self::$events[] = [$action, $new['target'] ?? null]; }
}

class pm_Config
{
    public static function get($name, $default = null) { return $default; }
}

/** Answers with dev/fixtures, or with $replies[command] when set, and records each call. */
class pm_ApiCli
{
    const RESULT_FULL = 1;
    public static $calls = [];
    public static $replies = [];

    public static function callSbin($wrapper, array $args, $result)
    {
        // infrafence-panel --timeout <n> <command> [args]
        $command = $args[2];
        self::$calls[] = array_slice($args, 2);
        $reply = self::$replies[$command]
            ?? json_decode(file_get_contents(dirname(__DIR__) . '/dev/fixtures/' . str_replace('-', '_', $command) . '.json'), true);
        return ['code' => $reply['ok'] ? 0 : 1, 'stdout' => json_encode($reply) . "\n", 'stderr' => ''];
    }
}
