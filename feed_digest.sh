#!/usr/bin/bash
export SMTP_HOST=
export SMTP_PORT=
export SMTP_USER=
export SMTP_PASS=
export MAIL_FROM=
export MAIL_TO=
export MAIL_SUBJECT="Feeds $(date +%Y-%m-%d_%H-%M-%S)"

ruby feed_digest.rb

