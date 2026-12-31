# frozen_string_literal: true

class ChangeVersionsStatusToNotNull < ActiveRecord::Migration[8.1]
  def change
    change_column_null :versions, :status, false
  end
end
