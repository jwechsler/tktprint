# Widths of text in the Boca's Verdana (<RTF3,pt>), so a line can be wrapped before it is
# sent: the printer itself never wraps, and a centered field (<CTR>) that is too long runs
# on past its box. Widths come from the font's advance widths and ignore kerning, so they
# run slightly wide.
module VerdanaMetrics
  METRICS_FILE = Rails.root.join('config', 'font_metrics', 'verdana.yml')
  PRINTER_DOTS_PER_INCH = 300
  POINTS_PER_INCH = 72
  # Characters outside code page 1252 print as '?' (see Fgl.printer_bytes)
  REPLACEMENT_CHARACTER = '?'.ord

  def self.width_in_dots(text, point_size)
    em_in_dots = point_size * PRINTER_DOTS_PER_INCH / POINTS_PER_INCH.to_f
    font_units = text.to_s.each_codepoint.sum { |codepoint| widths.fetch(codepoint, widths.fetch(REPLACEMENT_CHARACTER)) }
    font_units * em_in_dots / units_per_em
  end

  def self.widths
    metrics.fetch('widths')
  end

  def self.units_per_em
    metrics.fetch('units_per_em')
  end

  def self.metrics
    @metrics ||= YAML.load_file(METRICS_FILE).freeze
  end
end
