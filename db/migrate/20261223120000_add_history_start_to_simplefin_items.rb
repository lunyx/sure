class AddHistoryStartToSimplefinItems < ActiveRecord::Migration[8.1]
  def change
    add_column :simplefin_items, :history_start, :string, null: false, default: "two_years_back"
  end
end
