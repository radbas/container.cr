require "../../src/radbas-container"

class D; end

class S
  def initialize(@d : D); end
end

class C < Radbas::Container
  register(S)
end
