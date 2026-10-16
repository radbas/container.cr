require "../../src/radbas-container"

class S
  def initialize(o : Object); end
end

class C < Radbas::Container
  register(S)
end
