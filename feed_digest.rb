#!/usr/bin/env ruby
# frozen_string_literal: true

require "cgi"
require "digest"
require "net/http"
require "net/smtp"
require "optparse"
require "rss"
require "sqlite3"
require "uri"

Entry = Struct.new(:key, :feed_url, :feed_title, :title, :link, :published, :summary, keyword_init: true)

def parse_options(argv)
  options = {
    feeds_file: ENV.fetch("FEEDS_FILE", "feeds.txt"),
    db_path: ENV.fetch("FEED_DB", "feeds.sqlite3"),
    smtp_host: ENV.fetch("SMTP_HOST", "localhost"),
    smtp_port: Integer(ENV.fetch("SMTP_PORT", "587")),
    smtp_user: ENV["SMTP_USER"],
    smtp_pass: ENV["SMTP_PASS"],
    mail_from: ENV["MAIL_FROM"],
    mail_to: ENV["MAIL_TO"],
    subject: ENV.fetch("MAIL_SUBJECT", "Syndication Digest"),
    dry_run: false,
    output_html: nil,
    max_redirects: 5
  }

  OptionParser.new do |opts|
    opts.banner = "Usage: feed_digest.rb [options]"
    opts.on("-f", "--feeds PATH", "Text file with feed URLs (one per line)") { |v| options[:feeds_file] = v }
    opts.on("-d", "--db PATH", "SQLite database path") { |v| options[:db_path] = v }
    opts.on("--from ADDR", "Sender email address") { |v| options[:mail_from] = v }
    opts.on("--to ADDR", "Recipient email address") { |v| options[:mail_to] = v }
    opts.on("--subject TEXT", "Email subject") { |v| options[:subject] = v }
    opts.on("--smtp-host HOST", "SMTP server host") { |v| options[:smtp_host] = v }
    opts.on("--smtp-port PORT", Integer, "SMTP server port") { |v| options[:smtp_port] = v }
    opts.on("--smtp-user USER", "SMTP username") { |v| options[:smtp_user] = v }
    opts.on("--smtp-pass PASS", "SMTP password") { |v| options[:smtp_pass] = v }
    opts.on("--dry-run", "Do not send email or update SQLite") { options[:dry_run] = true }
    opts.on("--output PATH", "Write generated HTML to a file") { |v| options[:output_html] = v }
    opts.on("-h", "--help", "Show this help") do
      puts opts
      exit 0
    end
  end.parse!(argv)

  options
end

def load_feed_urls(path)
  raise "Feeds file not found: #{path}" unless File.exist?(path)

  File.readlines(path, chomp: true)
      .map { |line| line.sub(/#.*$/, "").strip }
      .reject(&:empty?)
      .uniq
end

def open_db(path)
  db = SQLite3::Database.new(path)
  db.results_as_hash = true
  db.execute(<<~SQL)
    CREATE TABLE IF NOT EXISTS seen_entries (
      entry_key TEXT PRIMARY KEY,
      feed_url TEXT NOT NULL,
      title TEXT,
      link TEXT,
      seen_at TEXT NOT NULL DEFAULT (datetime('now'))
    )
  SQL
  db
end

def fetch_body(url, limit = 5)
  raise "Too many redirects for #{url}" if limit <= 0

  uri = URI.parse(url)
  raise "Unsupported URL scheme: #{uri.scheme}" unless %w[http https].include?(uri.scheme)

  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = (uri.scheme == "https")
  http.open_timeout = 15
  http.read_timeout = 20

  request = Net::HTTP::Get.new(uri.request_uri)
  request["User-Agent"] = "RubyFeedDigest/1.0 (+cli)"

  response = http.request(request)
  case response
  when Net::HTTPSuccess
    response.body
  when Net::HTTPRedirection
    location = response["location"]
    raise "Redirect missing Location header for #{url}" unless location

    next_url = URI.join(uri, location).to_s
    fetch_body(next_url, limit - 1)
  else
    raise "HTTP #{response.code} #{response.message} for #{url}"
  end
end

def extract_entries(feed_url, xml)
  feed = RSS::Parser.parse(xml, false)
  raise "Unrecognized syndication format for #{feed_url}" unless feed

  entries = []

  case feed
  when RSS::Atom::Feed
    feed_title = feed.title&.content.to_s.strip
    feed_title = feed_url if feed_title.empty?

    feed.items.each do |item|
      title = item.title&.content.to_s.strip
      link = item.link&.href.to_s.strip
      id = item.id&.content.to_s.strip
      published = (item.updated&.content || item.published&.content).to_s.strip
      summary = (item.summary&.content || item.content&.content).to_s

      raw_key = [feed_url, id, link, title, published].reject(&:empty?).join("|")
      entries << Entry.new(
        key: Digest::SHA256.hexdigest(raw_key),
        feed_url: feed_url,
        feed_title: feed_title,
        title: title.empty? ? "(Untitled)" : title,
        link: link,
        published: published,
        summary: summary
      )
    end
  when RSS::Rss
    feed_title = feed.channel&.title.to_s.strip
    feed_title = feed_url if feed_title.empty?

    feed.items.each do |item|
      title = item.title.to_s.strip
      link = item.link.to_s.strip
      guid = item.guid&.content.to_s.strip
      published = item.pubDate.to_s.strip
      summary = (item.respond_to?(:content_encoded) && item.content_encoded) ? item.content_encoded.to_s : item.description.to_s

      raw_key = [feed_url, guid, link, title, published].reject(&:empty?).join("|")
      entries << Entry.new(
        key: Digest::SHA256.hexdigest(raw_key),
        feed_url: feed_url,
        feed_title: feed_title,
        title: title.empty? ? "(Untitled)" : title,
        link: link,
        published: published,
        summary: summary
      )
    end
  else
    # RSS 1.0 (RDF)
    feed_title = feed.channel&.title.to_s.strip
    feed_title = feed_url if feed_title.empty?

    feed.items.each do |item|
      title = item.title.to_s.strip
      link = item.link.to_s.strip
      published = item.date.to_s.strip
      summary = item.description.to_s

      raw_key = [feed_url, link, title, published].reject(&:empty?).join("|")
      entries << Entry.new(
        key: Digest::SHA256.hexdigest(raw_key),
        feed_url: feed_url,
        feed_title: feed_title,
        title: title.empty? ? "(Untitled)" : title,
        link: link,
        published: published,
        summary: summary
      )
    end
  end

  entries
end

def seen?(db, entry_key)
  row = db.get_first_row("SELECT 1 FROM seen_entries WHERE entry_key = ? LIMIT 1", [entry_key])
  !row.nil?
end

def mark_seen!(db, entries)
  return if entries.empty?

  db.transaction do
    stmt = db.prepare(<<~SQL)
      INSERT OR IGNORE INTO seen_entries (entry_key, feed_url, title, link)
      VALUES (?, ?, ?, ?)
    SQL
    entries.each do |e|
      stmt.execute(e.key, e.feed_url, e.title, e.link)
    end
    stmt.close
  end
end

def sanitize_summary_html(raw_html)
  # Strip scripts/styles/iframes while keeping basic readable text; fall back to escaped text.
  cleaned = raw_html.to_s
                    .gsub(/<(script|style|iframe|object|embed)[^>]*>.*?<\/\1>/im, "")
                    .gsub(/<[^>]+>/, " ")
                    .gsub(/\s+/, " ")
                    .strip
  CGI.escapeHTML(cleaned[0, 600]) + (cleaned.length > 600 ? "..." : "")
end

def build_html_digest(entries, subject)
  grouped = entries.group_by(&:feed_title)

  sections = grouped.map do |feed_title, items|
    rows = items.map do |item|
      safe_title = CGI.escapeHTML(item.title)
      safe_link = CGI.escapeHTML(item.link)
      safe_pub = CGI.escapeHTML(item.published)
      safe_summary = sanitize_summary_html(item.summary)

      link_html = item.link.empty? ? safe_title : %(<a href="#{safe_link}" style="color:#0b57d0;text-decoration:none;">#{safe_title}</a>)
      meta_html = safe_pub.empty? ? "" : %(<div style="font-size:12px;color:#555555;margin:2px 0 6px 0;">#{safe_pub}</div>)
      body_html = safe_summary.empty? ? "" : %(<p style="margin:0;color:#222222;line-height:1.45;">#{safe_summary}</p>)

      <<~HTML
        <li style="margin-bottom:16px;padding-bottom:12px;border-bottom:1px solid #e5e7eb;">
          <div style="font-size:16px;font-weight:600;">#{link_html}</div>
          #{meta_html}
          #{body_html}
        </li>
      HTML
    end.join("\n")

    <<~HTML
      <section style="margin-bottom:28px;">
        <h2 style="font-size:18px;margin:0 0 12px 0;padding-bottom:6px;border-bottom:2px solid #111827;color:#111827;">#{CGI.escapeHTML(feed_title)}</h2>
        <ul style="list-style:none;padding:0;margin:0;">
          #{rows}
        </ul>
      </section>
    HTML
  end.join("\n")

  <<~HTML
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="UTF-8">
      <title>#{CGI.escapeHTML(subject)}</title>
    </head>
    <body style="font-family:Arial,Helvetica,sans-serif;background:#f9fafb;margin:0;padding:24px;">
      <div style="max-width:720px;margin:0 auto;background:#ffffff;padding:24px;border:1px solid #e5e7eb;">
        <h1 style="font-size:22px;margin:0 0 6px 0;color:#111827;">#{CGI.escapeHTML(subject)}</h1>
        <p style="font-size:13px;color:#6b7280;margin:0 0 24px 0;">#{entries.size} new item(s)</p>
        #{sections}
      </div>
    </body>
    </html>
  HTML
end

def send_html_email(options, html_body)
  raise "Missing --from / MAIL_FROM" if options[:mail_from].to_s.empty?
  raise "Missing --to / MAIL_TO" if options[:mail_to].to_s.empty?

  boundary = "=_digest_#{Digest::SHA256.hexdigest("#{Time.now.to_f}-#{rand}")[0, 16]}"
  plain_fallback = "This digest contains HTML content. Total new items: HTML attached."

  headers = [
    "From: #{options[:mail_from]}",
    "To: #{options[:mail_to]}",
    "Subject: #{options[:subject]}",
    "MIME-Version: 1.0",
    "Content-Type: multipart/alternative; boundary=\"#{boundary}\""
  ]

  message = <<~MAIL
    #{headers.join("\r\n")}

    --#{boundary}
    Content-Type: text/plain; charset=UTF-8
    Content-Transfer-Encoding: 8bit

    #{plain_fallback}

    --#{boundary}
    Content-Type: text/html; charset=UTF-8
    Content-Transfer-Encoding: 8bit

    #{html_body}

    --#{boundary}--
  MAIL

  smtp = Net::SMTP.new(options[:smtp_host], options[:smtp_port])
  smtp.enable_starttls_auto if options[:smtp_port] != 465
  smtp.enable_tls if options[:smtp_port] == 465

  auth_type = options[:smtp_user] ? :plain : nil
  smtp.start(options[:smtp_host], options[:smtp_user], options[:smtp_pass], auth_type) do |session|
    session.send_message(message, options[:mail_from], options[:mail_to])
  end
end

options = parse_options(ARGV)
feed_urls = load_feed_urls(options[:feeds_file])
db = open_db(options[:db_path])

new_entries = []

feed_urls.each do |url|
  begin
    xml = fetch_body(url, options[:max_redirects])
    entries = extract_entries(url, xml)
    entries.each do |entry|
      new_entries << entry unless seen?(db, entry.key)
    end
  rescue StandardError => e
    warn "[warn] Failed processing #{url}: #{e.message}"
  end
end

if new_entries.empty?
  puts "No new entries found."
  exit 0
end

html = build_html_digest(new_entries, options[:subject])
File.write(options[:output_html], html) if options[:output_html]

if options[:dry_run]
  puts "Dry run: #{new_entries.size} new entry(ies) found. Email not sent; DB not updated."
  exit 0
end

send_html_email(options, html)
mark_seen!(db, new_entries)
puts "Sent #{new_entries.size} new entry(ies) to #{options[:mail_to]}."

