package InfraFence::DA::App;

# Controller for DirectAdmin » Extra Features » InfraFence (admin level).
#
# It knows nothing about DirectAdmin: it takes a request (method, params,
# form token, user), an Agent and an I18n object, and returns a response:
#   { code => 200, template => 'infrafence/main.tmpl', data => {...} }
#   { code => 303, location => 'index.raw?...' }
#
# Changes follow two steps. A GET (or a POST without confirm=1) only shows a
# confirmation page. The change runs on a POST with confirm=1 and a csrf field
# that matches the form token of the DirectAdmin session (InfraFence::DA::CGI).
#
# Same screens and rules as the WHM plugin (whm/plugin/lib/InfraFence/WHM/App.pm),
# from which this file is adapted.
#
# The plugin is part of the Basic, Pro and AutoMode plans. When the
# organization is not entitled to it (see entitlement()), no data command is
# called and no action runs: every page shows why, with zeros and empty lists.
#
# The agent's replies are described in docs/panel-json.md.

use strict;
use warnings;

use Time::HiRes ();

use InfraFence::DA::I18n  ();
use InfraFence::DA::Map   ();
use InfraFence::DA::Prefs ();
use InfraFence::DA::Score ();
use InfraFence::DA::Util qw(const_eq uri_escape);
use InfraFence::DA::Validate qw(valid_ip valid_note valid_actor valid_docroot valid_choice valid_https_url);

our $VERSION = '1.0.0';

our $SITE_URL       = 'https://infrafence.com';
our $ADD_SERVER_URL = 'https://infrafence.com/add-server';
# Settings > Billing in the InfraFence dashboard.
our $BILLING_URL    = 'https://infrafence.com/billing';
# Panel plugins in the InfraFence dashboard: where the plugin is updated, with
# a fresh signed install command (updating the agent never updates it).
our $PANELS_URL     = 'https://infrafence.com/panels';

# The plans that include the plugin, and why it is off otherwise: the values
# of the agent's `entitlement` (agent 1.0.34 and later), which are also the
# errors it answers every other command with when the plugin is off.
our @PAID_PLANS = qw(basic pro automode);
my @GATES       = qw(plan_required unpaid unknown);

our @PAGES = qw(overview bans allowlist logins clients findings events coexistence sites);

# Seconds for all the agent calls of the Overview together (it makes six, seven
# with the 7-day map).
our $OVERVIEW_DEADLINE = 25;

# The Overview's "needs attention" list: events of these severities in the
# last 24 hours, the most severe first, then the newest.
use constant ATTENTION_MAX => 10;
my %SEV_RANK = ( critical => 4, high => 3, warning => 2, medium => 2, low => 1, info => 0 );

# The Events page's severity filter: the lowest severity rank shown.
my %SEV_FILTER = ( all => 0, warning => 2, critical => 3 );
my @SEV_FILTERS = qw(all warning critical);

# Problem events and findings the agent says are resolved (agent 1.0.34 and
# later: `state`, `resolved_at`, `resolved_how`; docs/panel-json.md) count
# nowhere and leave "needs attention". Every other event, and every event of
# an older agent, counts as before. The Events page's state filter: open
# (anything not resolved), resolved, all. At most RESOLVED_MAX resolved
# problems are listed on the Overview; the rest are on the Events page.
my @STATE_FILTERS = qw(all open resolved);
use constant RESOLVED_MAX => 3;

# Where each action may be started from (the first one is the default) and
# what it acts on.
my %ACTIONS = (
    unban    => { pages => [qw(bans)],           target => 'ip' },
    allow    => { pages => [qw(allowlist bans logins clients)], target => 'ip' },
    disallow => { pages => [qw(allowlist)],      target => 'ip' },
    scan     => { pages => [qw(sites)],          target => 'path' },
);

# The agent accepts --limit 1-500.
my @BAN_LIMITS     = qw(500 100 250);
my @FINDING_LIMITS = qw(200 500);
my @EVENT_LIMITS   = qw(100 50 250 500);
my @FINDING_KINDS  = qw(all malware integrity);
my @BAN_SOURCES    = qw(local network automode manual);

# The known SSH logins and the database clients (agent 1.0.41 and later:
# `panel ssh-logins`, `panel db-clients`). An older agent does not know the
# commands: the page says which agent version it needs.
use constant LOGINS_LIMIT  => 500;
use constant CLIENTS_LIMIT => 500;
our $AGENT_FOR_ACCESS = '1.0.41';

# Product names of the database, cache and admin ports the agent may close.
my %PORT_NAMES = (
    3306  => 'MySQL/MariaDB',
    5432  => 'PostgreSQL',
    6379  => 'Redis',
    27017 => 'MongoDB',
    9200  => 'Elasticsearch',
    11211 => 'Memcached',
    2375  => 'Docker API',
    2376  => 'Docker API',
    5984  => 'CouchDB',
    8086  => 'InfluxDB',
);

# The event details shown on the Events page (agent 1.0.41 and later:
# `details` of `panel events`), in the order shown, with each one's length
# cap. Mail attacks: what the log line says the attacker targeted; WAF
# blocks: the vulnerability, attack type, rule set and site; an exposed
# database: where it listens.
my @DETAILS = (
    [ target_user      => 254 ], [ protocol => 20 ], [ auth_method => 20 ], [ attempts => 6 ],
    [ recipient        => 254 ], [ recipient_domain => 253 ], [ mta => 20 ],
    [ attack_type      => 40 ],  [ waf_ruleset => 40 ], [ domain => 253 ],
    [ service          => 40 ],  [ bind_address => 200 ],
);
my $CVE = qr/\ACVE-[0-9]{4}-[0-9]{4,7}\z/;
our $EXPLOITATION_URL = 'https://infrafence.com/exploitation';

# The agent lifts a ban on this server until the ban expires, at most 30 days.
use constant MAX_LIFT => 30 * 86400;

# Product names, not translated.
my %PANEL_NAMES = (
    cpanel      => 'cPanel & WHM',
    plesk       => 'Plesk',
    directadmin => 'DirectAdmin',
    cyberpanel  => 'CyberPanel',
    hestiacp    => 'HestiaCP',
    vestacp     => 'VestaCP',
    ispconfig   => 'ISPConfig',
    cloudpanel  => 'CloudPanel',
    cwp         => 'CWP',
    aapanel     => 'aaPanel',
    keyhelp     => 'KeyHelp',
    froxlor     => 'Froxlor',
    enhance     => 'Enhance',
    virtualmin  => 'Virtualmin',
    webmin      => 'Webmin',
    coolify     => 'Coolify',
    dokploy     => 'Dokploy',
    easypanel   => 'Easypanel',
    caprover    => 'CapRover',
    runcloud    => 'RunCloud',
    gridpane    => 'GridPane',
    forge       => 'Laravel Forge',
    ploi        => 'Ploi',
    bitnami     => 'Bitnami',
);

# Options besides agent, i18n and request:
#   prefs     an InfraFence::DA::Prefs (the user's language choice)
#   da_lang   the admin's own DirectAdmin language (en, it...), for "Same as DirectAdmin"
#   map_dir   where world.json and countries.json are
sub new {
    my ( $class, %args ) = @_;
    for (qw(agent i18n request)) {
        die "$_ required\n" unless $args{$_};
    }
    my $self = bless {%args}, $class;
    $self->{request}{params} ||= {};
    return $self;
}

sub run {
    my ($self) = @_;
    my $p    = $self->{request}{params};
    my $page = valid_choice( $p->{page}, \@PAGES, 'overview' );
    my $data = $self->_base($page);

    # The language can be changed on every page, with or without the agent.
    if ( defined $p->{action} && $p->{action} eq 'language' ) {
        return $self->_set_language( $page, $data );
    }

    return $self->_view( 'not_installed', $data ) unless $self->{agent}->installed;

    my $agent    = $self->{agent};
    my $acting   = defined $p->{action} && length $p->{action};
    my $overview = $page eq 'overview' && !$acting;
    $agent->deadline( Time::HiRes::time() + $OVERVIEW_DEADLINE ) if $overview && $agent->can('deadline');

    $data->{status} = $agent->call('status');
    my $error = $data->{status}{ok} ? '' : $data->{status}{error} || '';
    # The wrapper found no agent after all.
    return $self->_view( 'not_installed', $data ) if $error eq 'not_installed';
    # The gate refused: not a DirectAdmin admin, no live session, a page
    # process it cannot trust, or a DirectAdmin binary others can change.
    # Nothing else is asked.
    if ( $error =~ /\A(?:not_allowed|page_unprotected|da_untrusted)\z/ ) {
        $data->{status} = undef;
        _error( $data, $error );
        return $self->_view( 'denied', $data, 403 );
    }
    my $gate = entitlement( $data->{status} );
    $self->{gate} = $gate eq 'ok' ? undef : $gate;

    my $res = $self->_dispatch( $page, $data, $acting );
    $agent->deadline(undef) if $overview && $agent->can('deadline');
    return $res;
}

sub _dispatch {
    my ( $self, $page, $data, $acting ) = @_;
    my $p = $self->{request}{params};

    # Not entitled: no data command is called and no action runs, whatever
    # the request says (a forged POST included).
    if ( $self->{gate} ) {
        return $self->_gated( $acting ? _action_page( $p->{action}, $page ) : $page, $data, $acting ? 403 : 200 );
    }

    my $res;
    if ($acting) {
        $res = $self->_action( $p->{action}, $page, $data );
    }
    else {
        $self->_notice($data);
        $res = $self->_page( $page, $data );
    }
    # Every page of an entitled organization says when a newer plugin is out.
    $data->{plugin_update} = plugin_update( $data->{status} );

    # The agent refused a command because the plugin is not included (agent
    # 1.0.34 and later): nothing it may have answered before is shown.
    if ( my $denied = $self->{denied} ) {
        $self->{gate} = $denied;
        my $fresh = $self->_base( $acting ? _action_page( $p->{action}, $page ) : $page );
        $fresh->{status} = $data->{status};
        return $self->_gated( $fresh->{page}, $fresh, $acting ? 403 : 200 );
    }
    return $res;
}

# 'ok' when the plugin may show data and act, else why not: plan_required
# (Starter, or any plan without the plugin), unpaid (protection switched off,
# e.g. the subscription stopped) or unknown (the agent has no plan from the
# dashboard yet, or did not answer). The agent's own `entitlement` wins when
# it sends one; older agents send only `plan` and `protection`.
sub entitlement {
    my ($s) = @_;
    return 'unknown' unless ref $s eq 'HASH' && $s->{ok} && $s->{agent_running};
    my $e = $s->{entitlement};
    return $e if defined $e && !ref $e && grep { $e eq $_ } 'ok', @GATES;

    my $plan = defined $s->{plan} && !ref $s->{plan} && length $s->{plan} ? $s->{plan} : undef;
    my $prot = defined $s->{protection} && !ref $s->{protection} ? $s->{protection} : '';
    return 'plan_required' if defined $plan && !grep { $plan eq $_ } @PAID_PLANS;
    return 'unpaid'        if $prot eq 'disabled';
    return 'unknown'       if !defined $plan || ( exists $s->{entitled} && !$s->{entitled} );
    return 'ok';
}

# The newer plugin release the dashboard knows of (agent 1.0.35 and later:
# `plugin_latest` of `panel status`), or undef: when it is missing, not a
# version, or not newer than this plugin. Older agents send nothing.
sub plugin_update {
    my ($s) = @_;
    return undef unless ref $s eq 'HASH' && $s->{ok} && $s->{agent_running};
    my $latest = $s->{plugin_latest};
    return undef unless defined $latest && !ref $latest && $latest =~ /\A[0-9]{1,6}(?:\.[0-9]{1,6}){1,3}\z/;
    return version_cmp( $latest, $VERSION ) > 0 ? $latest : undef;
}

# Compares two versions number by number (1.0.10 is newer than 1.0.9); a
# missing part counts as 0.
sub version_cmp {
    my ( $x, $y ) = @_;
    my @x = split /\./, $x;
    my @y = split /\./, $y;
    for my $i ( 0 .. ( @x > @y ? $#x : $#y ) ) {
        my $c = ( $x[$i] || 0 ) <=> ( $y[$i] || 0 );
        return $c if $c;
    }
    return 0;
}

# Runs an agent command. Once the agent has refused one because the plugin is
# not included, the following ones are not run.
sub _call {
    my ( $self, @cmd ) = @_;
    return { ok => 0, error => $self->{denied}, message => '' } if $self->{denied};
    my $r = $self->{agent}->call(@cmd);
    $self->{denied} = $r->{error} if !$r->{ok} && defined $r->{error} && grep { $r->{error} eq $_ } @GATES;
    return $r;
}

# The page an action belongs to (as _action chooses it).
sub _action_page {
    my ( $name, $page ) = @_;
    my $spec = $ACTIONS{ defined $name ? $name : '' } or return $page;
    return valid_choice( $page, $spec->{pages}, $spec->{pages}[0] );
}

# A page while the plugin is not included: the status, zeros and empty lists.
sub _gated {
    my ( $self, $page, $data, $code ) = @_;
    $data->{gate} = $self->{gate};
    $data->{page} = $page;
    $data->{$_}   = [] for qw(bans entries findings events tools accounts logins clients);
    $data->{form} = {};
    if ( $page eq 'overview' && $self->_overview_state($data) && _running($data) ) {
        $data->{counts}    = { map { $_ => 0 } qw(attacks critical bans findings events warning) };
        $data->{attention} = { events => [], critical => 0, warning => 0, filter => 'warning' };
        $data->{map}       = InfraFence::DA::Map::view(
            reply => { ok => 1, total => { attacks => 0 }, countries => [], categories => [] },
            lang  => $self->{i18n}->lang,
            dir   => $self->{map_dir},
            range => $data->{range},
        );
        $data->{score} = { state => 'gated' };
    }
    return $self->_view( $page, $data, $code );
}

sub _base {
    my ( $self, $page ) = @_;
    return {
        L              => $self->{i18n},
        page           => $page,
        pages          => [@PAGES],
        script         => 'index.raw',
        csrf           => $self->{request}{token} || '',
        version        => $VERSION,
        site_url       => $SITE_URL,
        add_server_url => $ADD_SERVER_URL,
        billing_url    => $BILLING_URL,
        panels_url     => $PANELS_URL,
        exploitation_url => $EXPLOITATION_URL,
        panel_names    => \%PANEL_NAMES,
        languages      => [ map { { code => $_->[0], name => $_->[1] } } @InfraFence::DA::Prefs::LANGUAGES ],
        lang_choice    => $self->_lang_choice,
        da_lang_name   => _lang_name( InfraFence::DA::I18n::normalize( $self->{da_lang} ) ),
        errors         => [],
        sev_class      => {
            critical => 'danger',
            high     => 'danger',
            medium   => 'warning',
            warning  => 'warning',
            low      => 'info',
            info     => 'default',
        },
    };
}

sub _view {
    my ( $self, $view, $data, $code ) = @_;
    $data->{view} = $view;
    return { code => $code || 200, template => 'infrafence/main.tmpl', data => $data };
}

sub _page {
    my ( $self, $page, $data, $code ) = @_;
    $data->{page} = $page;
    my $method = "_page_$page";
    $self->$method($data);
    return $self->_view( $page, $data, $code );
}

sub _error {
    my ( $data, $code, $message ) = @_;
    push @{ $data->{errors} }, { ok => 0, error => $code, message => defined $message ? $message : '' };
    return;
}

sub _running {
    my ($data) = @_;
    return $data->{status} && $data->{status}{ok} && $data->{status}{agent_running};
}

# ---------------------------------------------------------------- language

# The language's own name, for one of the plugin's languages (en, it... pt).
sub _lang_name {
    my ($lang) = @_;
    for (@InfraFence::DA::Prefs::LANGUAGES) {
        return $_->[1] if InfraFence::DA::I18n::normalize( $_->[0] ) eq $lang;
    }
    return 'English';
}

# The stored choice ('it', 'pt-BR'...), or 'da' when the plugin follows DirectAdmin.
sub _lang_choice {
    my ($self) = @_;
    my $prefs = $self->{prefs} or return 'da';
    my $lang  = $prefs->lang( $self->{request}{actor} );
    return defined $lang ? $lang : 'da';
}

# POST action=language lang=<code>|da csrf=<token>: stores the admin's
# choice and goes back to the page. No confirmation step: it changes only how
# the plugin reads for this admin.
sub _set_language {
    my ( $self, $page, $data ) = @_;
    my $p = $self->{request}{params};
    unless ( $self->_csrf_ok ) {
        _error( $data, 'csrf' );
        return $self->_view( 'language', $data, 403 );
    }
    my $actor = valid_actor( $self->{request}{actor} );
    unless ( defined $actor ) {
        _error( $data, 'invalid_actor' );
        return $self->_view( 'language', $data, 403 );
    }
    my $want = defined $p->{lang} && $p->{lang} eq 'da' ? undef : InfraFence::DA::Prefs::valid_lang( $p->{lang} );
    unless ( defined $want || ( defined $p->{lang} && $p->{lang} eq 'da' ) ) {
        _error( $data, 'invalid_language' );
        return $self->_view( 'language', $data, 400 );
    }
    unless ( $self->{prefs} && $self->{prefs}->set_lang( $actor, $want ) ) {
        _error( $data, 'prefs_failed' );
        return $self->_view( 'language', $data, 500 );
    }
    return { code => 303, location => "index.raw?page=$page" };
}

# ---------------------------------------------------------------- actions

sub _action {
    my ( $self, $name, $page, $data ) = @_;
    my $p = $self->{request}{params};

    my $spec = $ACTIONS{$name};
    unless ($spec) {
        _error( $data, 'unknown_action' );
        return $self->_page( $page, $data, 400 );
    }
    $page = valid_choice( $page, $spec->{pages}, $spec->{pages}[0] );
    my %act = ( name => $name, page => $page );

    if ( $spec->{target} eq 'ip' ) {
        my $ip = valid_ip( $p->{ip} );
        unless ( defined $ip ) {
            _error( $data, 'invalid_ip' );
            return $self->_page( $page, $data, 400 );
        }
        $act{ip} = $ip;
        if ( $name eq 'allow' ) {
            # From the SSH logins and the database clients: a note saying where
            # it came from, unless one is given.
            my $note = valid_note( !defined $p->{note} && ( $page eq 'logins' || $page eq 'clients' )
                ? $self->{i18n}->t("$page.note") : $p->{note} );
            unless ( defined $note ) {
                _error( $data, 'invalid_note' );
                $data->{form} = { ip => $ip };
                return $self->_page( $page, $data, 400 );
            }
            $act{note} = $note;
        }
    }
    else {
        my $sites = $self->_call('sites');
        unless ( $sites->{ok} ) {
            push @{ $data->{errors} }, $sites;
            return $self->_page( $page, $data );
        }
        my @list = grep { ref $_ eq 'HASH' } @{ ref $sites->{sites} eq 'ARRAY' ? $sites->{sites} : [] };
        my $path = valid_docroot( $p->{path}, [ map { $_->{document_root} } @list ] );
        unless ( defined $path ) {
            _error( $data, 'not_a_document_root' );
            return $self->_page( $page, $data, 400 );
        }
        my @here = grep { defined $_->{document_root} && $_->{document_root} eq $path } @list;
        # The agent says in advance which document roots it will accept.
        unless ( grep { $_->{scannable} } @here ) {
            _error( $data, 'not_scannable' );
            return $self->_page( $page, $data, 400 );
        }
        $act{path}        = $path;
        $act{domains}     = [ map { $_->{domain} } @here ];
        ( $act{account} ) = map { $_->{account} } @here;
    }
    $data->{act} = \%act;

    my $confirmed = defined $p->{confirm} && $p->{confirm} eq '1';
    unless ( $confirmed && $self->_is_post ) {
        $self->_describe_ban( \%act ) if $name eq 'unban';
        return $self->_view( 'confirm', $data );
    }

    unless ( $self->_csrf_ok ) {
        _error( $data, 'csrf' );
        return $self->_view( 'confirm', $data, 403 );
    }
    my $actor = valid_actor( $self->{request}{actor} );
    unless ( defined $actor ) {
        _error( $data, 'invalid_actor' );
        return $self->_view( 'confirm', $data, 403 );
    }

    my @args = $name eq 'scan' ? ( $act{path} ) : ( $act{ip} );
    push @args, '--note', $act{note} if $name eq 'allow' && length $act{note};
    push @args, '--actor', $actor;

    my $reply = $self->_call( $name, @args );
    if ( $reply->{ok} ) {
        return { code => 303, location => "index.raw?page=$page&" . _notice_query( $name, \%act, $reply ) };
    }

    $reply->{action} = $name;
    push @{ $data->{errors} }, $reply;
    return $self->_page( $page, $data );
}

# What the success message needs from the agent's reply, as query parameters.
sub _notice_query {
    my ( $name, $act, $r ) = @_;
    my $code = $name eq 'allow' && $r->{already} ? 'allow_already' : "${name}_ok";
    my @q = ("notice=$code");
    if ( $name ne 'scan' ) {
        my $ip = valid_ip( $r->{ip} );
        push @q, 'ip=' . uri_escape( defined $ip ? $ip : $act->{ip} );
    }
    push @q, 'until=' . uri_escape( $r->{lifted_until} ) if _iso( $r->{lifted_until} );
    push @q, 'own=1'        if $r->{own_address};
    push @q, "source=$r->{source}" if defined valid_choice( $r->{source}, [@BAN_SOURCES], undef );
    push @q, 'unreported=1' if exists $r->{reported} && !$r->{reported};
    push @q, 'threat_feed=1' if $r->{threat_feed};
    push @q, 'pending=1'     if $r->{firewall_pending};
    push @q, 'banned=1'      if $r->{banned};
    return join '&', @q;
}

# For the confirmation page: the ban's source and when the lift will end, by
# the agent's rule (the ban's expiry, or 30 days from now, whichever is first).
sub _describe_ban {
    my ( $self, $act ) = @_;
    my $reply = $self->_call( 'bans', '--limit', '500' );
    return unless $reply->{ok};
    my ($ban) = grep { ref $_ eq 'HASH' && defined $_->{ip} && ( valid_ip( $_->{ip} ) || '' ) eq $act->{ip} } @{ $reply->{bans} || [] };
    return unless $ban;
    $act->{source} = valid_choice( $ban->{source}, [@BAN_SOURCES], undef );
    my $L       = $self->{i18n};
    my $cap     = $L->_now + MAX_LIFT;
    my $expires = $L->epoch( $ban->{expires} );
    my $until   = defined $expires && $expires < $cap ? $expires : $cap;
    my @g       = gmtime $until;
    $act->{until} = sprintf '%04d-%02d-%02dT%02d:%02d:%02dZ', $g[5] + 1900, $g[4] + 1, @g[ 3, 2, 1, 0 ];
}

sub _iso {
    my ($s) = @_;
    return defined $s && $s =~ /\A\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d(?:\.\d{1,9})?)?(?:Z|[+-]\d\d:?\d\d)\z/;
}

sub _is_post {
    my ($self) = @_;
    return uc( $self->{request}{method} || '' ) eq 'POST';
}

sub _csrf_ok {
    my ($self) = @_;
    my $req = $self->{request};
    return 0 unless $self->_is_post;

    my $token = $req->{token};
    return 0 unless defined $token && length $token >= 8;
    return 0 unless const_eq( $token, defined $req->{params}{csrf} ? $req->{params}{csrf} : '' );

    # DirectAdmin itself refuses a form whose Referer is not this server
    # (check_referer). When the browser says where the form came from and
    # DirectAdmin passes the host, the names must match as well, and the
    # ports: the one in the host, else the server's own port (DirectAdmin's
    # 2222 by default) or none (a proxy on 443).
    my ( $host, $port ) = _host_port( $req->{host} );
    return 1 unless length $host;
    my $server_port = defined $req->{port} && $req->{port} =~ /\A[0-9]{1,5}\z/ ? $req->{port} : '2222';
    for my $from ( $req->{origin}, $req->{referer} ) {
        next unless defined $from && length $from && $from ne 'null';
        my ($h) = $from =~ m{\Ahttps?://([^/?#]+)}i;
        my ( $from_host, $from_port ) = _host_port($h);
        return 0 unless length $from_host && $from_host eq $host;
        if ( length $port ) {
            return 0 unless ( length $from_port ? $from_port : '' ) eq $port;
        }
        else {
            return 0 unless !length $from_port || $from_port eq $server_port;
        }
    }
    return 1;
}

# 'Host.Example:2222' -> ('host.example', '2222'); '[2001:db8::1]:2222' keeps the brackets.
sub _host_port {
    my ($hp) = @_;
    return ( '', '' ) unless defined $hp && length $hp;
    my ( $h, $p ) = lc($hp) =~ m{\A(\[[0-9a-f:.]+\]|[^:\[\]]+)(?::(\d{1,5}))?\z};
    return ( '', '' ) unless defined $h;
    return ( $h, defined $p ? $p : '' );
}

sub _notice {
    my ( $self, $data ) = @_;
    my $p    = $self->{request}{params};
    my $code = valid_choice( $p->{notice}, [qw(unban_ok allow_ok allow_already disallow_ok scan_ok)], undef );
    return unless $code;
    # A notice is one of the fixed messages above. The values filled into it
    # are re-derived, never echoed: the address is re-parsed and printed in
    # canonical form, the date is re-formatted, the source is one of a list,
    # flags are on/off. No free text from the query string is shown.
    my %n = ( code => $code );
    if ( $code ne 'scan_ok' ) {
        $n{ip} = valid_ip( $p->{ip} );
        return unless defined $n{ip};
    }
    $n{source} = valid_choice( $p->{source}, [@BAN_SOURCES], undef );
    delete $n{source} unless defined $n{source};
    for (qw(unreported threat_feed pending banned own)) {
        $n{$_} = 1 if defined $p->{$_} && $p->{$_} eq '1';
    }
    $n{until} = $p->{until} if _iso( $p->{until} );
    $data->{notice} = \%n;
}

# ---------------------------------------------------------------- pages

sub _list {
    my ( $self, $data, $reply, $field ) = @_;
    if ( $reply->{ok} ) {
        my $list = $reply->{$field};
        return [ grep { ref $_ eq 'HASH' } ( ref $list eq 'ARRAY' ? @$list : () ) ];
    }
    $data->{list_error} = $reply;
    return [];
}

# AutoMode is passed through from the dashboard as an object whose fields are
# not fixed yet. Show on/off when it says so, otherwise its state as sent.
sub _automode {
    my ($am) = @_;
    return undef unless ref $am eq 'HASH';
    return $am->{enabled} ? 'on' : 'off' if exists $am->{enabled} && !ref $am->{enabled};
    for my $k (qw(state mode status)) {
        return $am->{$k} if defined $am->{$k} && !ref $am->{$k} && length $am->{$k};
    }
    return 'unknown';
}

# The status row of the Overview; false when the agent did not answer.
sub _overview_state {
    my ( $self, $data ) = @_;
    my $s = $data->{status};
    return 0 unless $s->{ok};

    my $disabled = defined $s->{protection} && !ref $s->{protection} && $s->{protection} eq 'disabled';
    $data->{protection} =
        !$s->{agent_running}  ? 'stopped'
      : $disabled             ? 'disabled'
      : $s->{suspended}       ? 'suspended'
      : !$s->{connected}      ? 'offline'
      : $s->{monitor_mode}    ? 'monitor'
      :                         'protected';
    $data->{automode}      = _automode( $s->{automode} );
    $data->{dashboard_url} = valid_https_url( $s->{dashboard_url} );

    my $range = valid_choice( $self->{request}{params}{range}, [ map { $_->[0] } @InfraFence::DA::Map::RANGES ], '24h' );
    $data->{range} = $range;
    return 1;
}

sub _page_overview {
    my ( $self, $data ) = @_;
    return unless $self->_overview_state($data);
    return unless _running($data);
    my $L     = $self->{i18n};
    my $range = $data->{range};
    my %c;

    my $bans = $self->_call( 'bans', '--limit', '1' );
    $c{bans} = $bans->{total} if $bans->{ok};

    my $findings = $self->_call( 'findings', '--limit', '500' );
    if ( $findings->{ok} ) {
        $c{findings} = scalar grep { ref $_ eq 'HASH' && ( $_->{status} || '' ) eq 'detected' && !_resolved($_) } @{ $findings->{findings} || [] };
    }

    my $events = $self->_call( 'events', '--since', '24h', '--limit', '500' );
    if ( $events->{ok} ) {
        my @ev = grep { ref $_ eq 'HASH' } @{ ref $events->{events} eq 'ARRAY' ? $events->{events} : [] };
        $c{events}      = scalar @ev;
        $c{events_more} = @ev >= 500 ? 1 : 0;
        $data->{attention} = _attention( [ grep { !_resolved($_) } @ev ], $L );
        $data->{attention}{resolved} = _resolved_recent( \@ev, $L );
        $c{critical} = $data->{attention}{critical};
        $c{warning}  = $data->{attention}{warning};
    }
    $data->{counts} = \%c;

    my $map = $self->_call( 'map', '--hours', InfraFence::DA::Map::range_hours($range) );
    $data->{map} = InfraFence::DA::Map::view( reply => $map, lang => $L->lang, dir => $self->{map_dir}, range => $range );
    # The key figure is always the last 24 hours, whatever window the map shows.
    if ( $range eq '24h' ) {
        $c{attacks} = $data->{map}{total} if defined $data->{map}{total};
    }
    else {
        my $day = InfraFence::DA::Map::view( reply => $self->_call( 'map', '--hours', 24 ), lang => $L->lang, dir => $self->{map_dir}, range => '24h' );
        $c{attacks} = $day->{total} if defined $day->{total};
    }

    my $score = $self->_call('score');
    $data->{score} = InfraFence::DA::Score::view( reply => $score, number => sub { $L->number( $_[0] ) } );

    $data->{verdict} =
        $c{critical}                    ? { tone => 'critical', key => 'critical', n => $c{critical} }
      : $c{findings}                    ? { tone => 'critical', key => 'findings', n => $c{findings} }
      : $c{warning}                     ? { tone => 'warning',  key => 'warning',  n => $c{warning} }
      : $data->{protection} ne 'protected' ? { tone => 'warning', key => 'state' }
      :                                   { tone => 'ok', key => 'ok' };
}

# Critical and warning events of the last 24 hours, the most severe first,
# then the newest; at most ATTENTION_MAX, with the count of each level.
sub _attention {
    my ( $events, $L ) = @_;
    my ( %n, @list );
    for my $e (@$events) {
        my $sev  = defined $e->{severity} && !ref $e->{severity} ? $e->{severity} : '';
        my $rank = $SEV_RANK{$sev} || 0;
        next unless $rank >= $SEV_FILTER{warning};
        my $level = $rank >= $SEV_FILTER{critical} ? 'critical' : 'warning';
        $n{$level}++;
        my $row = { %$e, level => $level, rank => $level eq q{critical} ? 1 : 0, ip => valid_ip( $e->{source_ip} ) };
        event_details($row);
        push @list, $row;
    }
    @list = map { $_->[1] }
      sort { $b->[1]{rank} <=> $a->[1]{rank} || $b->[0] <=> $a->[0] }
      map { [ $L->epoch( $_->{time} ) || 0, $_ ] } @list;
    splice @list, ATTENTION_MAX if @list > ATTENTION_MAX;
    return { events => \@list, critical => $n{critical} || 0, warning => $n{warning} || 0,
             filter => $n{critical} ? 'critical' : 'warning' };
}

# Whether the agent says this problem event or finding is resolved.
sub _resolved {
    my ($x) = @_;
    return ref $x eq 'HASH' && defined $x->{state} && !ref $x->{state} && $x->{state} eq 'resolved' ? 1 : 0;
}

# The state shown for an event: resolved, open (also every event of an agent
# without `state`), or '' for an event that is not a problem (state null).
sub _state_of {
    my ($e) = @_;
    return 'resolved' if _resolved($e);
    return 'open' if !exists $e->{state} || ( defined $e->{state} && !ref $e->{state} && $e->{state} eq 'open' );
    return '';
}

# Problems of the last 24 hours (warning and above) that are resolved, the
# most recently resolved first, one per subject: at most RESOLVED_MAX, and
# how many there are.
sub _resolved_recent {
    my ( $events, $L ) = @_;
    my ( %seen, @list );
    for my $e ( map { $_->[1] } sort { $b->[0] <=> $a->[0] } map { [ $L->epoch( $_->{resolved_at} ) || 0, $_ ] } grep { _resolved($_) } @$events ) {
        my $sev = defined $e->{severity} && !ref $e->{severity} ? $e->{severity} : '';
        next unless ( $SEV_RANK{$sev} || 0 ) >= $SEV_FILTER{warning};
        my $subject = defined $e->{subject} && !ref $e->{subject} ? $e->{subject} : '';
        next if length $subject && $seen{$subject}++;
        push @list, { %$e, map { $_ => ( defined $e->{$_} && !ref $e->{$_} ? $e->{$_} : undef ) } qw(resolved_at resolved_how) };
    }
    my $n = scalar @list;
    splice @list, RESOLVED_MAX if @list > RESOLVED_MAX;
    return { events => \@list, n => $n };
}

sub _page_bans {
    my ( $self, $data ) = @_;
    my $limit = valid_choice( $self->{request}{params}{limit}, \@BAN_LIMITS, $BAN_LIMITS[0] );
    $data->{limit}  = $limit;
    $data->{limits} = [ sort { $a <=> $b } @BAN_LIMITS ];
    my $reply = $self->_call( 'bans', '--limit', $limit );
    $data->{bans}         = $self->_list( $data, $reply, 'bans' );
    $data->{total}        = $reply->{ok} && defined $reply->{total} ? $reply->{total} : scalar @{ $data->{bans} };
    $data->{monitor_mode} = $reply->{ok} && $reply->{monitor_mode} ? 1 : 0;
}

sub _page_allowlist {
    my ( $self, $data ) = @_;
    my $reply = $self->_call('allowlist');
    $data->{entries} = $self->_list( $data, $reply, 'allowlist' );
    $data->{form} ||= {};
    # Pre-fill the form from ?ip=, but not with the address a notice or a
    # failed action is about.
    return if $data->{notice} || $self->{request}{params}{action};
    my $ip = valid_ip( $self->{request}{params}{ip} );
    $data->{form}{ip} = $ip if defined $ip && !defined $data->{form}{ip};
}

sub _page_findings {
    my ( $self, $data ) = @_;
    my $p     = $self->{request}{params};
    my $limit = valid_choice( $p->{limit}, \@FINDING_LIMITS, $FINDING_LIMITS[0] );
    my $kind  = valid_choice( $p->{kind}, \@FINDING_KINDS, 'all' );
    $data->{limit}  = $limit;
    $data->{limits} = [ sort { $a <=> $b } @FINDING_LIMITS ];
    $data->{kind}   = $kind;
    $data->{kinds}  = [@FINDING_KINDS];

    my $reply = $self->_call( 'findings', '--limit', $limit );
    my $all   = $self->_list( $data, $reply, 'findings' );
    for my $f (@$all) {
        $f->{state_view} = _resolved($f) ? 'resolved' : '';
        ref $f->{$_} and delete $f->{$_} for qw(resolved_at resolved_how);
    }
    my %count = ( all => scalar @$all );
    $count{ $_->{kind} || '' }++ for @$all;
    $data->{kind_count} = \%count;
    $data->{total}      = $reply->{ok} && defined $reply->{total} ? $reply->{total} : scalar @$all;
    $data->{findings}   = $kind eq 'all' ? $all : [ grep { ( $_->{kind} || '' ) eq $kind } @$all ];
}

sub _page_events {
    my ( $self, $data ) = @_;
    my $p     = $self->{request}{params};
    my $limit = valid_choice( $p->{limit}, \@EVENT_LIMITS, $EVENT_LIMITS[0] );
    my $sev   = valid_choice( $p->{severity}, \@SEV_FILTERS, 'all' );
    my $state = valid_choice( $p->{state}, \@STATE_FILTERS, 'all' );
    $data->{limit}      = $limit;
    $data->{limits}     = [ sort { $a <=> $b } @EVENT_LIMITS ];
    $data->{severity}   = $sev;
    $data->{severities} = [@SEV_FILTERS];
    $data->{state_filter} = $state;
    $data->{states}       = [@STATE_FILTERS];
    my $all = $self->_list( $data, $self->_call( 'events', '--limit', $limit ), 'events' );
    my $rank_of = sub { $SEV_RANK{ defined $_[0]{severity} && !ref $_[0]{severity} ? $_[0]{severity} : '' } || 0 };
    my $in_state = sub { $state eq 'all' || ( $state eq 'resolved' ? 1 : 0 ) == _resolved( $_[0] ) };
    # Each filter's counts are within the other filter.
    my %count = ( all => 0 );
    my %state_count = ( all => 0, open => 0, resolved => 0 );
    for my $e (@$all) {
        $e->{state_view} = _state_of($e);
        event_details($e);
        ref $e->{$_} and delete $e->{$_} for qw(resolved_at resolved_how);
        my $rank = $rank_of->($e);
        if ( $in_state->($e) ) {
            $count{all}++;
            $count{warning}++  if $rank >= $SEV_FILTER{warning};
            $count{critical}++ if $rank >= $SEV_FILTER{critical};
        }
        if ( $rank >= $SEV_FILTER{$sev} ) {
            $state_count{all}++;
            $state_count{ _resolved($e) ? 'resolved' : 'open' }++;
        }
    }
    $data->{sev_count}   = \%count;
    $data->{state_count} = \%state_count;
    $data->{any_events}  = scalar @$all;
    $data->{events}      = [ grep { $rank_of->($_) >= $SEV_FILTER{$sev} && $in_state->($_) } @$all ];
}

# The event's details as the Events page shows them (agent 1.0.41 and later):
# `facts`, a list of { key, value } in the order of @DETAILS, the CVEs it
# names (`cves`, well formed and unique, at most 10) and a one-line
# `summary` ("info@example.com · IMAP · PLAIN", "CVE-2021-44228", the
# addresses a database listens on). Values that are not short text are left
# out; everything is escaped where it is printed. An older agent sends no
# details: nothing is added.
sub event_details {
    my ($e) = @_;
    my $d = ref $e->{details} eq 'HASH' ? $e->{details} : {};
    delete $e->{details};
    my $type = defined $e->{type} && !ref $e->{type} ? $e->{type} : '';
    my %v;
    for (@DETAILS) {
        my ( $k, $max ) = @$_;
        my $x = $d->{$k};
        next unless defined $x && !ref $x;
        $x =~ s/\A\s+//;
        $x =~ s/\s+\z//;
        next if $x eq '' || length $x > $max || !_plain($x);
        $v{$k} = $x;
    }
    delete $v{attempts} if defined $v{attempts} && $v{attempts} !~ /\A[0-9]{1,6}\z/;
    delete $v{bind_address} unless $type eq 'db_exposed';
    $v{$_} = uc $v{$_} for grep { defined $v{$_} } qw(protocol auth_method);
    $v{recipient_domain} = lc $v{recipient_domain} if defined $v{recipient_domain};

    my ( %seen, @cves );
    for my $x ( $d->{cve}, $d->{cves} ) {
        next unless defined $x && !ref $x;
        for my $c ( split /,/, substr( $x, 0, 200 ) ) {
            $c =~ s/\A\s+|\s+\z//g;
            $c = uc $c;
            push @cves, $c if $c =~ $CVE && !$seen{$c}++;
        }
    }
    splice @cves, 10 if @cves > 10;

    $e->{facts}  = [ map { { key => $_->[0], value => $v{ $_->[0] } } } grep { defined $v{ $_->[0] } } @DETAILS ];
    $e->{cves}   = \@cves;
    # "\xe2\x86\x92" is the UTF-8 arrow: all text here is bytes.
    my $mailbox = defined $v{recipient} ? "\xe2\x86\x92 $v{recipient}" : $v{target_user};
    my @summary = grep { defined $_ && length $_ } $mailbox, $v{protocol}, $v{auth_method};
    @summary = @cves                 if !@summary && @cves;
    @summary = ( $v{bind_address} )  if !@summary && defined $v{bind_address};
    $e->{summary} = join ' · ', @summary;
    return $e;
}

sub _access_reply {
    my ( $self, $data, $reply, $field ) = @_;
    if ( !$reply->{ok} && defined $reply->{error} && $reply->{error} eq 'unknown_command' ) {
        $data->{needs_agent} = $AGENT_FOR_ACCESS;
        return [];
    }
    return $self->_list( $data, $reply, $field );
}

# Known SSH logins of the last 30 days (`panel ssh-logins`).
sub _page_logins {
    my ( $self, $data ) = @_;
    my $reply = $self->_call( 'ssh-logins', '--limit', LOGINS_LIMIT );
    my @rows;
    for my $r ( @{ $self->_access_reply( $data, $reply, 'logins' ) } ) {
        last if @rows >= LOGINS_LIMIT;
        my $ip = valid_ip( $r->{ip} ) or next;
        my @users = grep { defined $_ && !ref $_ && length($_) && length($_) <= 64 && _plain($_) }
          @{ ref $r->{users} eq 'ARRAY' ? $r->{users} : [] };
        splice @users, 5 if @users > 5;
        my $country = defined $r->{country} && !ref $r->{country} && $r->{country} =~ /\A[A-Z]{2}\z/ ? $r->{country} : undef;
        # Agent 1.0.41 with SSH service users: whether the login guard
        # protects the address, and why not. Without `protected`, nothing is
        # claimed either way.
        my ( $protection, @svc );
        if ( exists $r->{protected} ) {
            $data->{has_protection} = 1;
            my $np = ref $r->{not_protected} eq 'HASH' ? $r->{not_protected} : undef;
            if ( ref $r->{protected} ) {
                # Not a boolean: nothing is claimed for this address.
            }
            elsif ( $r->{protected} ) {
                $protection = 'protected';
            }
            else {
                my $reason = defined $np && defined $np->{reason} && !ref $np->{reason} ? $np->{reason} : '';
                $protection = $reason eq 'listed' ? 'listed' : 'service_user';
                for my $u ( @{ $np && ref $np->{users} eq 'ARRAY' ? $np->{users} : [] } ) {
                    next unless ref $u eq 'HASH';
                    my $name = $u->{user};
                    next unless defined $name && !ref $name && length $name && length $name <= 64 && _plain($name);
                    my $n = defined $u->{networks} && !ref $u->{networks} && $u->{networks} =~ /\A[0-9]{1,6}\z/ ? $u->{networks} : undef;
                    push @svc, { user => $name, networks => $n, listed => $u->{listed} && !ref $u->{listed} ? 1 : 0 };
                    last if @svc >= 5;
                }
            }
        }
        push @rows, {
            ip       => $ip,
            protection    => $protection,
            service_users => \@svc,
            users    => \@users,
            country  => $country,
            country_name => defined $country ? InfraFence::DA::Map::country_name( $self->{map_dir}, $self->{i18n}->lang, $country ) : undef,
            first_at => _iso( $r->{first_at} ) ? $r->{first_at} : undef,
            last_at  => _iso( $r->{last_at} ) ? $r->{last_at} : undef,
            logins   => defined $r->{logins} && $r->{logins} =~ /\A[0-9]{1,9}\z/ ? $r->{logins} : undef,
            seen     => $r->{imported} && $r->{live} ? 'both' : $r->{live} ? 'live' : 'logs',
            allowed  => $r->{allowed} ? 1 : 0,
        };
    }
    $data->{logins}     = \@rows;
    $data->{total}      = $reply->{ok} && defined $reply->{total} && $reply->{total} =~ /\A[0-9]{1,9}\z/ ? $reply->{total} : scalar @rows;
    $data->{scanned_at} = $reply->{ok} && _iso( $reply->{scanned_at} ) ? $reply->{scanned_at} : undef;
    $data->{answered}   = $reply->{ok} ? 1 : 0;
}

# Regular and declared clients of the database ports (`panel db-clients`).
sub _page_clients {
    my ( $self, $data ) = @_;
    my $reply = $self->_call('db-clients');
    my ( @rows, %ports );
    for my $r ( @{ $self->_access_reply( $data, $reply, 'clients' ) } ) {
        last if @rows >= CLIENTS_LIMIT;
        my $port = defined $r->{port} && !ref $r->{port} && $r->{port} =~ /\A[1-9][0-9]{0,4}\z/ && $r->{port} <= 65535 ? $r->{port} : next;
        my $ip     = valid_ip( $r->{ip} );
        my $range  = defined $ip ? undef : _cidr( $r->{ip} );
        next unless defined $ip || defined $range;
        my $source = defined $r->{source} && !ref $r->{source} && $r->{source} =~ /\A[a-z0-9_]{1,40}\z/ ? $r->{source} : next;
        my $host   = defined $r->{host} && !ref $r->{host} && length $r->{host} <= 255 && _plain( $r->{host} ) ? $r->{host} : undef;
        push @rows, {
            port       => $port,
            port_name  => $PORT_NAMES{$port},
            ip         => defined $ip ? $ip : $range,
            range      => defined $range ? 1 : 0,
            source     => $source,
            observed   => $source eq 'observed' ? 1 : 0,
            host       => $source eq 'observed' ? undef : $host,
            days       => defined $r->{days} && !ref $r->{days} && $r->{days} =~ /\A[0-9]{1,2}\z/ ? $r->{days} : undef,
            first_seen => _iso( $r->{first_seen} ) ? $r->{first_seen} : undef,
            last_seen  => _iso( $r->{last_seen} ) ? $r->{last_seen} : undef,
            allowed    => $r->{allowed} ? 1 : 0,
        };
        $ports{$port}++;
    }
    $data->{clients}     = \@rows;
    $data->{port_count}  = scalar keys %ports;
    $data->{unlisted}    = scalar grep { !$_->{allowed} } @rows;
    $data->{total}       = $reply->{ok} && defined $reply->{total} && $reply->{total} =~ /\A[0-9]{1,9}\z/ ? $reply->{total} : scalar @rows;
    $data->{min_days}    = $reply->{ok} && defined $reply->{min_days} && $reply->{min_days} =~ /\A[0-9]{1,2}\z/ ? $reply->{min_days} : 3;
    $data->{window_days} = $reply->{ok} && defined $reply->{window_days} && $reply->{window_days} =~ /\A[0-9]{1,2}\z/ ? $reply->{window_days} : 7;
}

# Text from the agent that is shown as it is (mailboxes, user names, hosts):
# valid UTF-8 without control, format (bidi overrides, zero-width) or line
# separator characters, so it cannot pass for another name.
sub _plain {
    my ($s) = @_;
    my $chars = $s;
    return 0 unless utf8::decode($chars);
    return $chars !~ /[\p{Cc}\p{Cf}\x{2028}\x{2029}]/;
}

# A CIDR range in canonical form as the agent prints it ("198.51.100.0/24",
# "2001:db8::/48"), or undef.
sub _cidr {
    my ($s) = @_;
    return undef unless defined $s && !ref $s && length $s <= 49;
    my ( $addr, $len ) = $s =~ m{\A([^/]+)/([0-9]{1,3})\z} or return undef;
    my $ip = valid_ip($addr);
    return undef unless defined $ip;
    my $max = $ip =~ /:/ ? 128 : 32;
    return undef if $len > $max || $len =~ /\A0[0-9]/;
    return "$ip/$len";
}

sub _page_coexistence {
    my ( $self, $data ) = @_;
    my $reply = $self->_call('coexistence');
    $data->{tools} = $self->_list( $data, $reply, 'tools' );
    $data->{mode}  = $reply->{mode} if $reply->{ok};
}

sub _page_sites {
    my ( $self, $data ) = @_;
    my $reply = $self->_call('sites');
    my $sites = $self->_list( $data, $reply, 'sites' );
    my ( %by, @order );
    for my $s (@$sites) {
        my $acct = defined $s->{account} ? $s->{account} : '';
        push @order, $acct unless $by{$acct};
        push @{ $by{$acct} }, $s;
    }
    $data->{accounts}             = [ map { { account => $_, sites => $by{$_} } } sort @order ];
    $data->{site_count}           = scalar @$sites;
    $data->{account_count}        = scalar grep { length } @order;
    $data->{covered_count}        = scalar grep { $_->{scan_covered} } @$sites;
    $data->{malware_scan_enabled} = $reply->{ok} ? $reply->{malware_scan_enabled} : undef;
    $data->{control_panel}        = $reply->{ok} ? $reply->{control_panel} : undef;
}

1;
