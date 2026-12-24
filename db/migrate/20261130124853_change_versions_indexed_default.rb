# frozen_string_literal: true

class ChangeVersionsIndexedDefault < ActiveRecord::Migration[8.1]
  def change
    change_column_default :versions, :indexed, from: true, to: false
  end
end
