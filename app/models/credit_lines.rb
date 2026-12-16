# The credit lines of a ticket, ready to print: each credit keeps its own line (credit_1,
# credit_2, and any line breaks inside them), a credit too wide for the title box continues
# on the next line, and everything past MAX_LINES, or past the room left in the box, is dropped.
module CreditLines
  MAX_LINES = 3

  POINT_SIZE = 6
  LINE_HEIGHT = 46

  Line = Struct.new(:text, :point_size, :height)

  # max_width: dots a line may take; max_height: dots of box left for all credit lines
  def self.for(order, max_width:, max_height:)
    lines = credits(order).flat_map { |credit| wrap(credit, max_width, POINT_SIZE) }
                          .map { |text| Line.new(text, POINT_SIZE, LINE_HEIGHT) }

    fitting(lines.first(MAX_LINES), max_height)
  end

  def self.credits(order)
    [order.credit_1, order.credit_2].flat_map { |credit| credit.to_s.split(/\r?\n/) }.map(&:squish).reject(&:blank?)
  end

  # Breaks between words. A single word wider than max_width stays whole on its own line.
  def self.wrap(text, max_width, point_size)
    text.split.each_with_object([]) do |word, lines|
      candidate = lines.empty? ? word : "#{lines.last} #{word}"
      if lines.any? && VerdanaMetrics.width_in_dots(candidate, point_size) <= max_width
        lines[-1] = candidate
      else
        lines << word
      end
    end
  end

  def self.fitting(lines, max_height)
    used_height = 0
    lines.take_while { |line| (used_height += line.height) <= max_height }
  end
end
