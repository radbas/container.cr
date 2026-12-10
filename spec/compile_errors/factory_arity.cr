require "../../src/radbas-container"

class S; end

class C < Radbas::Container
  register(S, factory: ->(x : Int32) { S.new })
end
