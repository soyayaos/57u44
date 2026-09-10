#!/bin/sh
set -e

cat > /etc/postfix/smtp_header_checks_custom <<HEADERCHECKS
/^Received: from .*\(Postfix\)/  REPLACE Received: from ${POSTFIX_myhostname} ([${PX_BIND_IP}]) by ${POSTFIX_myhostname} (Postfix)
/^Received:/                     IGNORE
/^X-Originating-IP:/             IGNORE
/^X-Mailer:/                     IGNORE
/^X-PHP-Originating-Script:/     IGNORE
/^User-Agent:/                   IGNORE
HEADERCHECKS

postconf -e "smtp_header_checks=regexp:/etc/postfix/smtp_header_checks_custom"
