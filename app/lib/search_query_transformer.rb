# frozen_string_literal: true

class SearchQueryTransformer < Parslet::Transform
  SUPPORTED_PREFIXES = %w(
    has
    is
    language
    from
    before
    after
    during
    in
  ).freeze

  class TransformerError < StandardError; end
  class QueryError < StandardError; end

  class Query
    def initialize(clauses, options = {})
      raise ArgumentError if options[:current_account].nil?

      @clauses = clauses
      @options = options

      flags_from_clauses!
      validate_clauses!
    end

    def request
      statuses = Status.public_visibility.without_reblogs
      statuses = statuses.where(library_condition, account_id: @options[:current_account].id) if @flags['in'] == 'library'

      must_clauses.each { |clause| statuses = statuses.where(*clause.to_query) }
      must_not_clauses.each { |clause| statuses = statuses.where(*SearchQueryTransformer.negate(clause.to_query)) }
      filter_clauses.each { |clause| statuses = statuses.where(*clause.to_query) }

      statuses
    end

    private

    def validate_clauses!
      # At least one clause should be a positive match unless searching within the library
      # `from:me` (or `from:<self>`) is effectively a library-scoped query, so allow it without `in:library`
      return if @flags['in'] == 'library'
      return if filter_clauses.any? { |clause| clause.is_a?(PrefixClause) && clause.prefix == 'from' && !clause.negated? && clause.term == @options[:current_account].id }

      raise QueryError, 'At least one keyword or phrase is required' if (must_clauses + filter_clauses).none? { |clause| clause.is_a?(TermClause) && clause.term.present? }
    end

    def clauses_by_operator
      @clauses_by_operator ||= @clauses.compact.group_by(&:operator)
    end

    def flags_from_clauses!
      @flags = clauses_by_operator.fetch(:flag, []).to_h { |clause| [clause.prefix, clause.term] }
    end

    def must_clauses
      clauses_by_operator.fetch(:must, [])
    end

    def must_not_clauses
      clauses_by_operator.fetch(:must_not, [])
    end

    def filter_clauses
      clauses_by_operator.fetch(:filter, [])
    end

    def library_condition
      <<~SQL.squish
        statuses.account_id = :account_id
        OR EXISTS (SELECT 1 FROM mentions WHERE mentions.status_id = statuses.id AND mentions.account_id = :account_id AND NOT mentions.silent)
        OR EXISTS (SELECT 1 FROM favourites WHERE favourites.status_id = statuses.id AND favourites.account_id = :account_id)
        OR EXISTS (SELECT 1 FROM bookmarks WHERE bookmarks.status_id = statuses.id AND bookmarks.account_id = :account_id)
        OR EXISTS (SELECT 1 FROM statuses boosts WHERE boosts.reblog_of_id = statuses.id AND boosts.account_id = :account_id AND boosts.deleted_at IS NULL)
        OR EXISTS (SELECT 1 FROM poll_votes WHERE poll_votes.poll_id = statuses.poll_id AND poll_votes.account_id = :account_id)
      SQL
    end
  end

  class Operator
    class << self
      def symbol(str)
        case str
        when '+', nil
          :must
        when '-'
          :must_not
        else
          raise TransformerError, "Unknown operator: #{str}"
        end
      end
    end
  end

  class TermClause
    attr_reader :operator, :term

    def initialize(operator, term)
      @operator = Operator.symbol(operator)
      @term = term
    end

    def to_query
      return ['FALSE'] if term.blank?

      if term.start_with?('#')
        [<<~SQL.squish, Tag.normalize_value_for(:name, term.delete_prefix('#'))]
          EXISTS (SELECT 1 FROM statuses_tags JOIN tags ON tags.id = statuses_tags.tag_id
                  WHERE statuses_tags.status_id = statuses.id AND tags.name = ?)
        SQL
      else
        words = term.split
        [Array.new(words.size, 'statuses.text &@ ?').join(' AND '), *words]
      end
    end
  end

  class PhraseClause < TermClause
    def to_query
      term.present? ? ['statuses.text &@ ?', term] : ['FALSE']
    end
  end

  class PrefixClause
    EPOCH_RE = /\A\d+\z/

    attr_reader :operator, :prefix, :term

    def initialize(prefix, operator, term, options = {})
      @prefix = prefix
      @negated = operator == '-'
      @options = options
      @operator = :filter

      case prefix
      when 'has', 'is'
        @filter = :properties
        @term = term
      when 'language'
        @filter = :language
        @term = language_code_from_term(term)
      when 'from'
        @filter = :account_id
        @term = account_id_from_term(term)
      when 'before'
        @filter = :created_at
        @term = { lt: date_from_term(term), time_zone: @options[:current_account]&.user_time_zone.presence || 'UTC' }
      when 'after'
        @filter = :created_at
        @term = { gt: date_from_term(term), time_zone: @options[:current_account]&.user_time_zone.presence || 'UTC' }
      when 'during'
        @filter = :created_at
        @term = { gte: date_from_term(term), lte: date_from_term(term), time_zone: @options[:current_account]&.user_time_zone.presence || 'UTC' }
      when 'in'
        @operator = :flag
        @term = term
      else
        raise TransformerError, "Unknown prefix: #{prefix}"
      end
    end

    def to_query
      condition = case @filter
                  when :properties
                    property_condition
                  when :created_at
                    date_condition
                  else
                    ["statuses.#{@filter} = ?", term]
                  end

      negated? ? SearchQueryTransformer.negate(condition) : condition
    end

    def negated?
      @negated
    end

    private

    def property_condition
      case term
      when 'reply', 'sensitive'
        ["statuses.#{term} = TRUE"]
      when 'media', 'image', 'video', 'audio'
        media_condition
      when 'poll'
        ['EXISTS (SELECT 1 FROM polls WHERE polls.id = statuses.poll_id)']
      when 'quote'
        ['EXISTS (SELECT 1 FROM quotes WHERE quotes.status_id = statuses.id)']
      when 'link'
        ['EXISTS (SELECT 1 FROM preview_cards_statuses WHERE preview_cards_statuses.status_id = statuses.id)']
      when 'embed'
        [<<~SQL.squish, PreviewCard.types.fetch('video')]
          EXISTS (SELECT 1 FROM preview_cards_statuses JOIN preview_cards ON preview_cards.id = preview_cards_statuses.preview_card_id
                  WHERE preview_cards_statuses.status_id = statuses.id AND preview_cards.type = ?)
        SQL
      else
        ['FALSE']
      end
    end

    def media_condition
      displayed_attachments = <<~SQL.squish
        SELECT media_attachments.type FROM media_attachments
        WHERE media_attachments.status_id = statuses.id
          AND (statuses.ordered_media_attachment_ids IS NULL OR media_attachments.id = ANY(statuses.ordered_media_attachment_ids))
        ORDER BY array_position(statuses.ordered_media_attachment_ids, media_attachments.id), media_attachments.id
        LIMIT #{Status::MEDIA_ATTACHMENTS_LIMIT}
      SQL

      return ["EXISTS (#{displayed_attachments})"] if term == 'media'

      ["EXISTS (SELECT 1 FROM (#{displayed_attachments}) displayed WHERE displayed.type = ?)", MediaAttachment.types.fetch(term)]
    end

    def date_condition
      value = term.values.first
      epoch = EPOCH_RE.match?(value)
      timestamp = epoch ? Time.at(Rational(value.to_i, 1_000)).utc : local_timestamp(value)
      calendar_day = !epoch && !Date._iso8601(value).key?(:hour)

      case prefix
      when 'before'
        ['statuses.created_at < ?', timestamp]
      when 'after'
        calendar_day ? ['statuses.created_at >= ?', timestamp.advance(days: 1)] : ['statuses.created_at > ?', timestamp]
      when 'during'
        calendar_day ? ['statuses.created_at >= ? AND statuses.created_at < ?', timestamp, timestamp.advance(days: 1)] : ['statuses.created_at = ?', timestamp]
      end
    end

    def local_timestamp(value)
      # Use the same ISO 8601 parser as validation, including dates with omitted components.
      date = DateTime.iso8601(value)
      return date.to_time.utc if Date._iso8601(value).key?(:offset)

      Time.find_zone!(term[:time_zone]).local(date.year, date.month, date.day, date.hour, date.min, date.sec + date.sec_fraction)
    end

    def account_id_from_term(term)
      return @options[:current_account]&.id || -1 if term == 'me'

      username, domain = term.gsub(/\A@/, '').split('@')
      domain = nil if TagManager.instance.local_domain?(domain)
      account = Account.find_remote(username, domain)

      # If the account is not found, we want to return empty results, so return
      # an ID that does not exist
      account&.id || -1
    end

    def language_code_from_term(term)
      language_code = term

      return language_code if LanguagesHelper::SUPPORTED_LOCALES.key?(language_code.to_sym)

      language_code = term.downcase

      return language_code if LanguagesHelper::SUPPORTED_LOCALES.key?(language_code.to_sym)

      language_code = term.split(/[_-]/).first.downcase

      return language_code if LanguagesHelper::SUPPORTED_LOCALES.key?(language_code.to_sym)

      term
    end

    def date_from_term(term)
      DateTime.iso8601(term) unless term.match?(EPOCH_RE) # This will raise Date::Error if the date is invalid
      term
    end
  end

  def self.negate(condition)
    sql, *values = condition
    ["(#{sql}) IS NOT TRUE", *values]
  end

  rule(clause: subtree(:clause)) do
    prefix   = clause[:prefix][:term].to_s.downcase if clause[:prefix]
    operator = clause[:operator]&.to_s
    term     = if clause[:phrase]
                 clause[:phrase].map { |word| word[:term].to_s }.join(' ')
               elsif clause[:shortcode]
                 ":#{clause[:shortcode][:term]}:"
               else
                 clause[:term].to_s
               end

    if clause[:prefix] && SUPPORTED_PREFIXES.include?(prefix)
      PrefixClause.new(prefix, operator, term, current_account: current_account)
    elsif clause[:prefix]
      TermClause.new(operator, "#{prefix} #{term}")
    elsif clause[:term] || clause[:shortcode]
      TermClause.new(operator, term)
    elsif clause[:phrase]
      PhraseClause.new(operator, term)
    else
      raise TransformerError, "Unexpected clause type: #{clause}"
    end
  end

  rule(junk: subtree(:junk)) do
    nil
  end

  rule(query: sequence(:clauses)) do
    Query.new(clauses, current_account: current_account)
  end
end
