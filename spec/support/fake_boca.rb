require 'socket'
require 'timeout'

# A printer that listens on a real TCP port and keeps what each connection sent, so specs
# exercise the same socket code that talks to the Boca.
class FakeBoca
  ADDRESS = '127.0.0.1'.freeze

  def initialize
    @server = TCPServer.new(ADDRESS, 0)
    @received = Queue.new
    @listener = Thread.new do
      loop do
        client = @server.accept
        @received << client.read.b
        client.close
      end
    rescue IOError, SystemCallError
      nil # the server was closed
    end
  end

  def port
    @server.addr[1]
  end

  def config
    { 'address' => ADDRESS, 'port' => port }
  end

  # The bytes of the next connection. Fails, rather than hangs, when nothing arrives.
  def next_job
    Timeout.timeout(5) { @received.pop }
  end

  def idle?
    @received.empty?
  end

  def close
    @server.close
    @listener.join
  end
end

module PrintedText
  # What a reader sees: the text between FGL commands, in the order it is sent
  def printed_text(bytes)
    bytes.dup.force_encoding('Windows-1252').encode('UTF-8')
         .split(/<[^<>]*>/).map { |text| text.delete('~').strip }.reject(&:empty?)
  end
end
