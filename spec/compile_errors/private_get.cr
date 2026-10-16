require "../../src/radbas-container"

class P; end

class C < Radbas::Container
  register(P)
end

C.new.get(P)
