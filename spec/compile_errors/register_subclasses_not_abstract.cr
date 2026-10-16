require "../../src/radbas-container"

class P; end

class C < Radbas::Container
  register_subclasses(P)
end
