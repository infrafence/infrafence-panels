# Sourced by run.sh. Runs an installed plugin page the way DirectAdmin would,
# through the fake DirectAdmin binary (so the gate finds it among its
# ancestors), as the account DirectAdmin runs it as:
#   page METHOD QUERY [BODY]   -> /tmp/page.out (status line, headers, body), /tmp/page.err
# PAGE_USER (default admin) is the account and USERNAME; PAGE_SESSION and
# PAGE_KEY the session (default: that account's live session in the fake
# tree); PAGE_LANG the DirectAdmin language; PAGE_SCRIPT the page (index.raw).
PLUGIN_DIR=/usr/local/directadmin/plugins/infrafence
page() {
    u=${PAGE_USER:-admin}
    body=${3:-}
    if [ "$1" = POST ]; then post=$body; else post=; fi
    env -i PATH=/usr/bin:/bin REQUEST_METHOD="$1" QUERY_STRING="$2" ${post:+POST="$post"} \
        USERNAME="$u" SESSION_ID="${PAGE_SESSION-Sess$u}" SESSION_KEY="${PAGE_KEY-Key${u}Key$u}" \
        LANGUAGE="${PAGE_LANG:-en}" SKIN_NAME=evolution HTTP_HOST=host.example:2222 SERVER_PORT=2222 \
        REMOTE_ADDR=192.0.2.10 \
        /usr/local/directadmin/directadmin page "$u" "$PLUGIN_DIR/admin/${PAGE_SCRIPT:-index.raw}" > /tmp/page.out 2>/tmp/page.err
}

# The form token of a session, as the plugin computes it (InfraFence::DA::CGI::session_token).
token() {
    u=${PAGE_USER:-admin}
    /usr/bin/perl -I"$PLUGIN_DIR/lib" -MInfraFence::DA::CGI -e 'print InfraFence::DA::CGI::session_token(@ARGV)' \
        "${PAGE_SESSION-Sess$u}" "${PAGE_KEY-Key${u}Key$u}"
}
