# frozen_string_literal: true

require "socket"

# Specs run offline (CLAUDE.md). A spec that forgets to fake a reader fails here, instead of quietly reaching
# ESPN and slowing the suite or depending on the network.
module NoNetworkInSpecs
  # Raised when a spec opens a network connection.
  class Blocked < StandardError; end

  # @param host [String]
  # @param port [Integer, String]
  # @raise [Blocked] always
  def self.refuse(host, port)
    raise Blocked, "a spec tried to reach #{host}:#{port}; pass a fake reader instead"
  end
end

TCPSocket.singleton_class.prepend(Module.new do
  def open(host, port, *)
    NoNetworkInSpecs.refuse(host, port)
  end
  alias_method :new, :open
end)

Socket.singleton_class.prepend(Module.new do
  def tcp(host, port, *, **)
    NoNetworkInSpecs.refuse(host, port)
  end
end)
