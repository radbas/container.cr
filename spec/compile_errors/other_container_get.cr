require "../../src/radbas-container"

class C < Radbas::Container; end

class D < Radbas::Container; end

C.new.get(D)
