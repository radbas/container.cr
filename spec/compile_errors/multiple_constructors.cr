require "../../src/radbas-container"

class S
  def initialize; end

  def initialize(@a : Int32); end
end

class C < Radbas::Container
  register(S)
end
