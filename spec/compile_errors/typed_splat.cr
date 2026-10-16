require "../../src/radbas-container"

class D; end

class S
  def initialize(*deps : D); end
end

class C < Radbas::Container
  register(D)
  register(S)
end
