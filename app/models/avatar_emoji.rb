# frozen_string_literal: true

class AvatarEmoji < ActiveModelSerializers::Model
  attributes :account, :shortcode

  HOST_LABEL = /#{Account::HOST_LABEL_CHAR}+(?:-+#{Account::HOST_LABEL_CHAR}+)*/
  REFERENCE = /:(?<shortcode>@(?<username>#{Account::USERNAME_RE})(?:@(?<host>#{HOST_LABEL}(?:\.#{HOST_LABEL})*))?):/i

  def self.from_status(status, author)
    body = author.local? ? [status.text] : remote_text_nodes(status.text)
    from_texts([status.spoiler_text, *body, *status.preloadable_poll&.options], author.domain)
  end

  def self.from_texts(texts, author_domain)
    references = {}

    texts.compact.each do |text|
      text.scan(REFERENCE) do
        match = Regexp.last_match
        references[match[:shortcode]] ||= [match[:username], match[:host] || author_domain]
      end
    end

    references.filter_map do |shortcode, (username, host)|
      domain = TagManager.instance.normalize_domain(host) unless TagManager.instance.local_domain?(host)
      account = Account.find_remote(username, domain)
      new(account: account, shortcode: shortcode) if account
    rescue Addressable::URI::InvalidURIError, IDN::Idna::IdnaError
      nil
    end
  end

  def self.remote_text_nodes(html)
    return [] unless html&.match?(/[@&]/)

    Nokogiri::HTML5.fragment(html).xpath('.//text()[not(ancestor::*[@class="invisible" or self::script or self::style])]').map(&:content)
  rescue ArgumentError # Nokogiri HTML5 parser limits
    []
  end
  private_class_method :remote_text_nodes

  def image
    @image ||= Image.new(account)
  end

  def visible_in_picker
    false
  end

  Image = Struct.new(:account) do
    def content_type
      account.avatar_content_type
    end

    def url(style = :original)
      style == :static ? account.avatar_static_url : account.avatar_original_url
    end
  end
end
