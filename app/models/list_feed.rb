# frozen_string_literal: true

class ListFeed < Feed
  def initialize(list)
    super(:list, list.id, recipient_id: list.account_id)
  end
end
