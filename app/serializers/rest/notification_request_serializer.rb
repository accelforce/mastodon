# frozen_string_literal: true

class REST::NotificationRequestSerializer < ActiveModel::Serializer
  attributes :id, :created_at, :updated_at, :notifications_count

  belongs_to :from_account, key: :account, serializer: REST::AccountSerializer
  belongs_to :last_status, serializer: REST::StatusSerializer

  def last_status
    status = object.last_status
    return if status&.unleakable_visibility? && !StatusPolicy.new(current_user&.account, status).show?

    status
  end

  def id
    object.id.to_s
  end

  def notifications_count
    object.notifications_count.to_s
  end
end
