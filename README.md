# feed_digest
RSS to Email in Ruby

feed_digest.rb was written completely by Gemini. See prompt.md for the only direction given to Gemini for the creation of the Ruby script.

You'll need to install the sqlite gem.

The file feeds.txt should contain your list of RSS URL's.  The # symbol works as a comment in this file.

A sqlite3 data file feeds.sqlite3 is created to maintain a list of those entries that you've already seen so that you only get new ones in each email.

    ruby feed_digest.rb --help
    
    Usage: feed_digest.rb [options]
        -f, --feeds PATH                 Text file with feed URLs (one per line)
        -d, --db PATH                    SQLite database path
            --from ADDR                  Sender email address
            --to ADDR                    Recipient email address
            --subject TEXT               Email subject
            --smtp-host HOST             SMTP server host
            --smtp-port PORT             SMTP server port
            --smtp-user USER             SMTP username
            --smtp-pass PASS             SMTP password
            --dry-run                    Do not send email or update SQLite
            --output PATH                Write generated HTML to a file
        -h, --help                       Show this help

Fill in the variables in feed_digest.sh to simplify invocation of the script.
