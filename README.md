# feed_digest
RSS to Email in Ruby

feed_digest.rb was written completely by Gemini. See prompt.txt for the only direction given to Gemini for the creation of the Ruby script.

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
