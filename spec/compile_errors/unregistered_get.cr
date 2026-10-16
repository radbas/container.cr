require "../../src/radbas-container"

class P; end

class C < Radbas::Container; end

C.new.get(P)
