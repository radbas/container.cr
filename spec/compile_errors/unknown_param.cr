require "../../src/radbas-container"

class S
  def initialize(@a : Int32); end
end

class C < Radbas::Container
  register(S, params: {b: 1})
end
