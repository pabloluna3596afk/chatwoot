class CreatePayphoneTokenizationData < ActiveRecord::Migration[7.1]
  def change
    create_consents
    create_payment_methods
    create_billing_mandates
  end

  private

  def create_consents
    create_table :payphone_consents do |t|
      t.references :account, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.references :source_payment, null: false, foreign_key: { to_table: :payphone_payments }
      t.string :purpose, null: false
      t.string :text_version, null: false
      t.string :text_digest, null: false, limit: 64
      t.datetime :accepted_at, null: false
      t.datetime :revoked_at
      t.timestamps
    end
  end

  def create_payment_methods
    create_table :payphone_payment_methods do |t|
      t.references :account, null: false, foreign_key: true
      t.references :storage_consent, null: false, foreign_key: { to_table: :payphone_consents }, index: { unique: true }
      t.string :status, null: false, default: 'active'
      t.string :environment, null: false
      t.string :store_id, null: false
      t.text :card_token
      t.text :holder_name
      t.text :holder_document
      t.text :holder_email
      t.text :holder_phone
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :payphone_payment_methods, :account_id, unique: true, where: "status = 'active'", name: 'index_payphone_methods_one_active_per_account'
  end

  def create_billing_mandates
    create_table :payphone_billing_mandates do |t|
      t.references :account, null: false, foreign_key: true
      t.references :payphone_payment_method, null: false, foreign_key: true
      t.references :consent, null: false, foreign_key: { to_table: :payphone_consents }, index: { unique: true }
      t.references :plan, null: false, foreign_key: true
      t.string :status, null: false, default: 'active'
      t.integer :amount_cents, null: false
      t.string :currency, null: false, limit: 3, default: 'USD'
      t.integer :interval_days, null: false, default: 30
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :payphone_billing_mandates, :payphone_payment_method_id,
              unique: true, where: "status = 'active'", name: 'index_payphone_mandates_one_active_per_method'
  end
end
