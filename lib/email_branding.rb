# frozen_string_literal: true

# Stixor branding for outgoing emails. See STIXOR.md.
#
# Email bodies stay editable as text in Settings > Personalization. This module turns that text into the
# branded design: a line holding only a link becomes a button, a line holding only bold text becomes a box,
# and a line holding only italic text becomes a small note.
module EmailBranding
  # The header is one picture, because Gmail's dark mode recolours everything except pictures: a logo on its own
  # would vanish or need a white box. Give a changed picture a new file name, because sent emails keep using this one.
  HEADER_PATH = '/stixor/email-header.png'
  WEBSITE_URL = ENV.fetch('EMAIL_WEBSITE_URL', 'https://stixor.com')
  SOURCE_CODE_URL = ENV.fetch('SOURCE_CODE_URL', 'https://github.com/Stixor-Technologies/docuseal/tree/stixor')

  CHARCOAL = '#2B2B2B'
  # Neutral greys: tinted ones turn brown or blue in Gmail's dark mode.
  GREY = '#5C5C5C'
  LIGHT_GREY = '#F5F5F5'

  TEXT_STYLE = 'margin:0 0 20px;font-size:16px;line-height:25px;overflow-wrap:anywhere;word-break:break-word;'
  NOTE_STYLE = "margin:0 0 20px;font-size:14px;line-height:22px;color:#{GREY};".freeze
  LINK_STYLE = "color:#{CHARCOAL};text-decoration:underline;word-break:break-word;".freeze
  BUTTON_STYLE = 'display:inline-block;padding:15px 30px;font-size:16px;line-height:20px;font-weight:bold;' \
                 'color:#FFFFFF;text-decoration:none;'
  TABLE_ATTRIBUTES = 'role="presentation" cellpadding="0" cellspacing="0" border="0"'

  module_function

  # The "Sent using DocuSeal" line in emails. Signing pages always keep the DocuSeal credit (licence term).
  def attribution?
    ENV['EMAIL_ATTRIBUTION'] == 'true'
  end

  def header_url(root_url)
    ENV['EMAIL_HEADER_URL'].presence || "#{root_url.to_s.chomp('/')}#{HEADER_PATH}"
  end

  def default_body(key, submitter)
    submission = submitter.submission

    I18n.with_locale(submission.account.locale) do
      without_sender_key = :"#{key}_without_sender"

      if submission.created_by_user&.full_name.blank? && I18n.exists?(without_sender_key, fallback: false)
        I18n.t(without_sender_key)
      else
        I18n.t(key)
      end
    end
  end

  def format_body(html, document_name: nil)
    doc = Nokogiri::HTML.fragment(html.to_s)

    doc.css('p').each { |paragraph| format_paragraph(paragraph, document_name) }
    doc.css('a:not([style])').each { |link| link['style'] = LINK_STYLE }

    doc.to_html(encoding: 'UTF-8')
  end

  def format_paragraph(paragraph, document_name)
    child = only_child(paragraph)
    link = child && (child.name == 'a' ? child : only_child(child))

    if link&.name == 'a' && link['href'].present? && link.text.strip != link['href']
      paragraph.replace(button_html(link))
    elsif child&.name.in?(%w[strong b])
      paragraph.replace(box_html(child, document_name))
    else
      paragraph['style'] = child&.name.in?(%w[em i]) ? NOTE_STYLE : TEXT_STYLE
      child.replace(child.children) if child&.name.in?(%w[em i])
    end
  end

  def only_child(node)
    children = node.children.reject { |child| child.text? && child.text.strip.empty? }

    children.first if children.one? && children.first.element?
  end

  def button_html(link)
    link.css('strong, b').each { |node| node.replace(node.children) }
    link['style'] = BUTTON_STYLE

    <<~HTML.squish
      <table #{TABLE_ATTRIBUTES} style="margin:26px 0;"><tr>
      <td bgcolor="#{CHARCOAL}" style="background-color:#{CHARCOAL};border-radius:6px;">
      #{link.to_html(encoding: 'UTF-8')}
      </td></tr></table>
    HTML
  end

  def box_html(node, document_name)
    if document_name.present? && node.text.squish == document_name.to_s.squish
      label = "<p style=\"margin:0 0 4px;font-size:13px;line-height:18px;color:#{GREY};\">#{I18n.t('document')}</p>"
    end

    <<~HTML.squish
      <table #{TABLE_ATTRIBUTES} width="100%" style="margin:0 0 20px;"><tr>
      <td style="background-color:#{LIGHT_GREY};border-radius:6px;padding:16px 18px;">#{label}
      <p style="margin:0;font-size:16px;line-height:23px;overflow-wrap:anywhere;word-break:break-word;">
      <b>#{node.inner_html(encoding: 'UTF-8')}</b></p>
      </td></tr></table>
    HTML
  end
end
