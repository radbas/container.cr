require "spec"
require "yaml"
require "../src/radbas-container"

class TestService
  getter priv

  def initialize(
    @priv : PrivateService,
    @auto : TestModule::AutoService,
  ); end
end

class SubService < TestService; end

class PrivateService; end

module TestModule
  class AutoService; end
end

module OtherModule
  class OtherAutoService; end
end

class MultiAutowireService
  getter other, timeout

  def initialize(
    @other : OtherModule::OtherAutoService,
    @timeout : Time::Span = 5.seconds,
  ); end
end

class ConfigService
  getter name, port

  def initialize(@name : String, @port : Int32 = 80); end
end

class ParamService
  getter dep

  def initialize(@dep : PrivateService); end
end

class CallFactoryService
  getter source

  def initialize(@source : String); end
end

class ProcFactoryService
  getter source

  def initialize(@source : String); end
end

abstract class AbstractService
  abstract def name : String
end

class ConcreteService < AbstractService
  def name : String
    "concrete"
  end
end

abstract class Handler; end

class FooHandler < Handler; end

class BarHandler < Handler; end

abstract class AbstractHandler < Handler; end

class FlakyService
  class_property attempts = 0
end

class CircularService; end

class TestContainer < Radbas::Container
  autowire(TestModule, OtherModule)
  register(TestService, public: true)
  register(PrivateService)
  register(MultiAutowireService, public: true)
  register(ConfigService, params: {name: "test"}, public: true)
  register(ParamService, params: {dep: get(PrivateService)}, public: true)
  register(CallFactoryService, factory: CallFactoryService.new("call"), public: true)
  register(ProcFactoryService, factory: -> { ProcFactoryService.new("proc") }, public: true)
  register(AbstractService, factory: ConcreteService.new, public: true)
  softmap(Handler, public: true)
  register(FlakyService, factory: -> {
    FlakyService.attempts += 1
    raise "flaky" if FlakyService.attempts == 1
    FlakyService.new
  }, public: true)
  register(CircularService, factory: -> {
    get(CircularService)
  }, public: true)
end
