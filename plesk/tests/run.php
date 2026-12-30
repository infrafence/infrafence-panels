<?php
// Unit tests of plib/library without Plesk: php tests/run.php

error_reporting(E_ALL);
set_error_handler(function ($level, $message, $file, $line) {
    throw new ErrorException($message, 0, $level, $file, $line);
});
require __DIR__ . '/stubs.php';
spl_autoload_register(function ($class) {
    if (strpos($class, 'Modules_Infrafence_') === 0) {
        require dirname(__DIR__) . '/src/plib/library/' . substr($class, 19) . '.php';
    }
});

$checks = 0;
$failures = [];

function same($expected, $actual, string $what): void
{
    global $checks, $failures;
    $checks++;
    if ($expected !== $actual) {
        $failures[] = "$what\n    expected " . json_encode($expected) . "\n    got      " . json_encode($actual);
    }
}

function fixture(string $name): array
{
    return json_decode(file_get_contents(dirname(__DIR__) . "/dev/fixtures/$name.json"), true);
}

/** Runs one request with a fresh log of agent calls: [HTTP status, body, commands run]. */
function request(string $method, string $action, array $query = [], array $body = []): array
{
    pm_ApiCli::$calls = [];
    [$status, $data] = (new Modules_Infrafence_Api())->handle($method, $action, $query, $body);
    return [$status, $data, array_column(pm_ApiCli::$calls, 0)];
}

pm_Session::$client = new pm_Client();

// --- Reads: the agent's reply as it is, with the arguments the wrapper accepts
$reads = [
    'status' => ['status'],
    'bans' => ['bans', '--limit', '500'],
    'allowlist' => ['allowlist'],
    'findings' => ['findings', '--limit', '500'],
    'events' => ['events', '--limit', '500'],
    'coexistence' => ['coexistence'],
    'sites' => ['sites'],
    'map' => ['map', '--hours', '24'],
    'score' => ['score'],
    'logins' => ['ssh-logins', '--limit', '500'],
    'clients' => ['db-clients'],
];
foreach ($reads as $action => $call) {
    [$status, $data] = request('GET', $action);
    $call = in_array($action, Modules_Infrafence_Api::GATED, true) ? [['status'], $call] : [$call];
    same([200, true, $call], [$status, $data['ok'], pm_ApiCli::$calls], "GET $action");
    same(405, request('POST', $action)[0], "POST $action is refused");
}
request('GET', 'map', ['hours' => '168']);
same([['map', '--hours', '168']], pm_ApiCli::$calls, 'the 7-day map');
request('GET', 'map', ['hours' => '24; id']);
same([['map', '--hours', '24']], pm_ApiCli::$calls, 'any other window is 24 hours');
request('GET', 'map', ['hours' => ['168']]);
same([['map', '--hours', '24']], pm_ApiCli::$calls, 'an array as the window');
same(404, request('GET', 'handle')[0], 'only the listed actions');

// --- Changes: administrator only, POST only, after a preflight
$changes = [
    'unban' => [['ip' => '203.0.113.7'], ['status', 'bans', 'unban']],
    'allow' => [['ip' => '198.51.100.77', 'note' => 'Known SSH login'], ['status', 'allow']],
    'disallow' => [['ip' => '198.51.100.4'], ['status', 'allowlist', 'disallow']],
    'scan' => [['document_root' => '/home/alice/public_html'], ['status', 'sites', 'scan']],
];
foreach ($changes as $action => [$body, $commands]) {
    same(405, request('GET', $action, $body)[0], "GET $action is refused");
    [$status, $data, $run] = request('POST', $action, [], $body);
    same([200, true, $commands], [$status, $data['ok'], $run], "POST $action");
}
same(400, request('POST', 'allow', [], ['ip' => '10.0.0.0/8'])[0], 'a range is refused');
same(400, request('POST', 'allow', [], ['ip' => '1.2.3.4', 'note' => "a\nb"])[0], 'a note with a line break');
same([409, []], [request('POST', 'scan', [], ['document_root' => '/etc'])[0], array_intersect(['scan'], array_column(pm_ApiCli::$calls, 0))], 'an unknown document root never reaches the agent');

pm_Session::$client->admin = false;
foreach (array_merge(array_keys($reads), array_keys($changes)) as $action) {
    [$status, , $run] = request(isset($reads[$action]) ? 'GET' : 'POST', $action);
    same([403, []], [$status, $run], "$action for a customer");
}
pm_Session::$client->admin = true;

// --- Plans: a change is refused before the agent is asked, whatever the agent version
$old = ['ok' => true, 'agent_running' => true];
$plans = [
    'ok' => [fixture('status'), $old + ['plan' => 'basic', 'protection' => 'active'], $old + ['plan' => 'automode']],
    'plan_required' => [fixture('status_plan_required'), $old + ['plan' => 'starter']],
    'unpaid' => [['entitlement' => 'unpaid'] + fixture('status'), $old + ['plan' => 'pro', 'protection' => 'disabled']],
    'unknown' => [['entitlement' => 'unknown'] + fixture('status'), $old + ['plan' => null], $old + ['plan' => 'pro', 'entitled' => false]],
];
foreach ($plans as $entitlement => $statuses) {
    foreach ($statuses as $i => $reply) {
        same($entitlement, Modules_Infrafence_Agent::entitlement($reply), "entitlement $entitlement #$i");
        pm_ApiCli::$replies = ['status' => $reply];
        foreach (Modules_Infrafence_Api::GATED as $action) {
            [$status, $data, $run] = request('GET', $action);
            same(
                $entitlement === 'ok' ? [200, null, 2] : [403, $entitlement, 1],
                [$status, $data['error'] ?? null, count($run)],
                "GET $action with $entitlement #$i"
            );
        }
        [$status, $data, $run] = request('POST', 'unban', [], ['ip' => '203.0.113.7']);
        if ($entitlement === 'ok') {
            same([200, true], [$status, $data['ok']], "unban with $entitlement #$i");
        } else {
            same([403, $entitlement, ['status']], [$status, $data['error'], $run], "unban with $entitlement #$i");
        }
    }
}
pm_ApiCli::$replies = ['status' => fixture('status_agent_not_running')];
same([503, 'agent_not_running'], [request('POST', 'allow', [], ['ip' => '1.2.3.4'])[0], request('POST', 'allow', [], ['ip' => '1.2.3.4'])[1]['error']], 'a stopped agent');

// --- The agent's messages cannot forge log lines
pm_ApiCli::$replies = ['score' => ['ok' => false, 'error' => 'not_connected', 'message' => "a\nb\x1b[31m"]];
pm_Log::$lines = [];
request('GET', 'score');
same(0, preg_match('/[\x00-\x1f]/', implode('', pm_Log::$lines)), 'control characters in the log');

if ($failures) {
    echo "FAILED:\n  " . implode("\n  ", $failures) . "\n";
    exit(1);
}
echo "PHP tests passed: $checks checks\n";
