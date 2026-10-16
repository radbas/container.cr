require "../../src/radbas-container"

abstract class A; end

class C < Radbas::Container
  register(A)
end
