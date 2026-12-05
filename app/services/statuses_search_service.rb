# frozen_string_literal: true

class StatusesSearchService < BaseService
  QUERY_TIMEOUT = ENV.fetch('PGROONGA_QUERY_TIMEOUT', '10s')

  def call(query, account = nil, options = {})
    return [] if account.nil? || options[:limit].to_i <= 0

    MastodonOTELTracer.in_span('StatusesSearchService#call') do |span|
      span.add_attributes(
        'search.offset' => options[:offset].to_i,
        'search.limit' => options[:limit].to_i,
        'search.backend' => 'pgroonga'
      )

      with_statement_timeout do
        parsed_query = SearchQueryTransformer.new.apply(SearchQueryParser.new.parse(query.to_s.strip), current_account: account)

        search(parsed_query.request, account, options).tap do |results|
          span.set_attribute('search.results.count', results.size)
        end
      end
    end
  rescue ActiveRecord::QueryCanceled, Parslet::ParseFailed
    []
  end

  private

  def with_statement_timeout
    Status.with_connection do |connection|
      connection.transaction(requires_new: true) do
        previous_timeout = connection.select_value('SHOW statement_timeout')
        connection.execute("SET LOCAL statement_timeout = #{connection.quote(QUERY_TIMEOUT)}")

        # A successful savepoint release would otherwise leave the timeout in
        # effect for the caller's transaction. Rollback handles the error path.
        yield.tap do
          connection.execute("SET LOCAL statement_timeout = #{connection.quote(previous_timeout)}")
        end
      end
    end
  end

  def search(request, account, options)
    limit = options[:limit].to_i
    offset = options[:offset].to_i
    results = []

    request = request.reorder(nil).includes(:account)
    request = request.where(account_id: options[:account_id]) if options[:account_id].present?
    request = request.where('statuses.id > ?', options[:min_id].to_i) if options[:min_id].present?
    request = request.where(id: ...options[:max_id].to_i) if options[:max_id].present?

    request.find_in_batches(batch_size: [limit, 100].max, order: :desc) do |batch|
      account.preload_relations!(batch.map(&:account_id), batch.map(&:account_domain))

      batch.each do |status|
        next if StatusFilter.new(status, account).filtered?

        if offset.positive?
          offset -= 1
          next
        end

        results << status
        return results if results.size == limit
      end
    end

    results
  end
end
