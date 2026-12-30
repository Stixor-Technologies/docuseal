# frozen_string_literal: true

# End-to-end check of the built image: two signers in order plus a view-only copy, from sending to the signed copy.
# Run inside a fresh container with `rails runner --skip-executor`.
# Emails are captured, never sent, and saved to PREVIEW_DIR.

require 'sidekiq/testing'

Sidekiq::Testing.inline!

ENV['SMTP_ADDRESS'] = 'localhost'
ENV['SMTP_FROM'] = 'support@example.com'
Rails.application.config.action_mailer.delivery_method = :test
ActionMailer::Base.delivery_method = :test
ActionController::Base.allow_forgery_protection = false

PREVIEW_DIR = ENV.fetch('PREVIEW_DIR', '/tmp/previews')
FileUtils.mkdir_p(PREVIEW_DIR)

def check(message, condition)
  abort("FAILED: #{message}") unless condition

  puts "ok - #{message}"
end

def mails = ActionMailer::Base.deliveries

def save_preview(name, mail)
  html = (mail.html_part || mail).decoded
  text = mail.text_part&.decoded

  File.write(File.join(PREVIEW_DIR, "#{name}.html"), html)
  File.write(File.join(PREVIEW_DIR, "#{name}.txt"), "Subject: #{mail.subject}\nTo: #{mail.to.join(', ')}\n\n#{text}")

  check("#{name}: Stixor header", html.include?('https://docuseal.example.com/stixor/email-header.png'))
  check("#{name}: no DocuSeal line", html.exclude?('Sent using') && text.to_s.exclude?('Sent using'))
  check("#{name}: no unfilled placeholders", "#{mail.subject}#{html}#{text}".exclude?('{'))
  check("#{name}: has a plain text version", text.present?)

  html
end

app = ActionDispatch::Integration::Session.new(Rails.application)
app.host! 'docuseal.example.com'

app.post '/setup', params: {
  account: { name: 'Example Technologies', timezone: 'UTC', locale: 'en-US' },
  user: { first_name: 'Sam', last_name: "O'Neil", email: 'sender@example.com', password: 'Test-password-1' },
  encrypted_config: { value: 'https://docuseal.example.com' }
}
check('first account created', User.count == 1)

user = User.first
pdf = Rack::Test::UploadedFile.new(ENV.fetch('SAMPLE_PDF'), 'application/pdf')
app.post '/templates_upload', params: { files: [pdf] }
template = Template.last
check('document uploaded', template&.schema.present?)

signers = [{ 'name' => 'Stixor', 'uuid' => SecureRandom.uuid }, { 'name' => 'Client', 'uuid' => SecureRandom.uuid }]
fields = signers.map.with_index do |signer, index|
  { 'uuid' => SecureRandom.uuid, 'submitter_uuid' => signer['uuid'], 'name' => "Signature #{index}",
    'type' => 'signature', 'required' => true, 'preferences' => {},
    'areas' => [{ 'x' => 0.1, 'y' => 0.3 + (index * 0.2), 'w' => 0.2, 'h' => 0.07, 'page' => 0,
                  'attachment_uuid' => template.schema.first['attachment_uuid'] }] }
end
template.update!(name: 'Schedule RS-000 (Test & Co)', submitters: signers, fields:)

app.post "/templates/#{template.id}/submissions", params: {
  submission: { '1' => { submitters: [{ uuid: signers[0]['uuid'], email: 'first@example.com' },
                                      { uuid: signers[1]['uuid'], email: 'second@example.com' }] } },
  cc_recipients: ['viewer@example.com'], preserve_order: '1', send_email: '1'
}
submission = Submission.last
check("submission created (HTTP #{app.response.status})", submission.present? && submission.submitters.count == 3)
check('only the first signer is emailed', mails.map(&:to) == [['first@example.com']])

html = save_preview('1-signature-request', mails.last)
check('subject names the document', mails.last.subject == 'Signature requested: Schedule RS-000 (Test & Co)')
check('request names the sender', Nokogiri::HTML(html).text.include?("Sam O'Neil at Example Technologies"))

def sign(app, submitter, field)
  mail = ActionMailer::Base.deliveries.find { |m| m.to == [submitter.email] }
  link = Nokogiri::HTML(mail.html_part.decoded).css('a').find { |a| a.text == 'Review and sign' }['href']
  app.get URI.parse(link).request_uri
  app.follow_redirect! while app.response.redirect?
  check("#{submitter.email}: signing page opens from the button", app.response.status == 200)
  check("#{submitter.email}: signing page keeps the DocuSeal credit and links the source",
        app.response.body.include?('DocuSeal</a>') && app.response.body.include?(EmailBranding::SOURCE_CODE_URL))

  blob = ActiveStorage::Blob.create_and_upload!(io: File.open(ENV.fetch('SAMPLE_PNG')), filename: 'signature.png',
                                                content_type: 'image/png')
  attachment = ActiveStorage::Attachment.create!(blob:, name: 'attachments', record: submitter)
  app.put "/s/#{submitter.slug}", params: { values: { field['uuid'] => attachment.uuid }, completed: 'true' }
  check("#{submitter.email}: signed (HTTP #{app.response.status})", submitter.reload.completed_at.present?)
end

first = submission.submitters.find_by(uuid: signers[0]['uuid'])
second = submission.submitters.find_by(uuid: signers[1]['uuid'])

sign(app, first, fields[0])
check('second signer is emailed next', mails.any? { |m| m.to == ['second@example.com'] })
viewer_mail = mails.find { |m| m.to == ['viewer@example.com'] }
check('viewer gets the view-only email with the last signer', viewer_mail.present?)
save_preview('2-view-only', viewer_mail)

sign(app, second, fields[1])
copies = mails.select { |m| m.subject.start_with?('Signed copy: ') }
check("signed copies sent (#{copies.flat_map(&:to).join(', ')})", copies.any?)
check('signed copy is attached', copies.first.attachments.any? { |a| a.mime_type == 'application/pdf' })
save_preview('3-signed-copy', copies.first)

[['4-completed', -> { SubmitterMailer.completed_email(second, user) }],
 ['5-verification-code', -> { SubmitterMailer.otp_verification_email(second) }],
 ['6-account-invitation', -> { UserMailer.invitation_email(user) }],
 ['7-reset-password', -> { Devise::Mailer.reset_password_instructions(user, 'token') }]].each do |name, build|
  Rails.application.executor.wrap { build.call.deliver_now }
  save_preview(name, mails.last)
end

completed = mails.find { |m| m.subject == 'Completed: Schedule RS-000 (Test & Co)' }
check('completed notice does not list the viewer as a signer',
      completed.html_part.decoded.exclude?('viewer@example.com'))

template.update!(preferences: { 'request_email_subject' => 'Custom subject',
                                'request_email_body' => "Dear client,\n\n[Open it]({submitter.link})\n\nRegards" })
Rails.application.executor.wrap { SubmitterMailer.invitation_email(first.reload).deliver_now }
html = save_preview('8-custom-wording', mails.last)
check('wording set on a template still wins', mails.last.subject == 'Custom subject' && html.include?('Dear client'))

template.update!(name: 'Example_Client_Master_Staff_Augmentation_Schedule_Form_With_A_Long_Name', preferences: {})
Rails.application.executor.wrap { SubmitterMailer.invitation_email(Submitter.find(first.id)).deliver_now }
save_preview('9-long-name', mails.last)

puts 'All checks passed.'
