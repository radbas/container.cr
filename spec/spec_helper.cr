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

  class RelativeService
    getter auto

    def initialize(@auto : AutoService); end
  end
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

class SlowService; end

class ConstantDefaultService
  DEFAULT = 5

  getter value

  def initialize(@value : Int32 = DEFAULT); end
end

class InheritedService < ParamService; end

class UnregisteredService; end

class NilableService
  getter priv, missing

  def initialize(
    @priv : PrivateService? = nil,
    @missing : UnregisteredService? = nil,
  ); end
end

class ExternalNameService
  getter dep, name

  def initialize(dependency @dep : PrivateService, label @name : String); end
end

class ContainerAwareService
  getter container

  def initialize(@container : TestContainer); end
end

class Crate(T)
  getter value : T

  def initialize(@value : T); end
end

class CrateConsumer
  getter crate

  def initialize(@crate : Crate(Int32)); end
end

class NilParamService
  getter name

  def initialize(@name : String? = "default"); end
end

class CircularService; end

module Collision
  class Service; end
end

class Collision__Service; end # ameba:disable Naming/TypeNames

class SplatService
  getter size : Int32

  def initialize(*tags)
    @size = tags.size
  end
end

class NamedOnlyService
  getter priv

  def initialize(*, @priv : PrivateService); end
end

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
  register_subclasses(Handler, public: true)
  register(FlakyService, factory: -> {
    FlakyService.attempts += 1
    raise "flaky" if FlakyService.attempts == 1
    FlakyService.new
  }, public: true)
  register(SlowService, factory: -> {
    sleep 10.milliseconds
    SlowService.new
  }, public: true)
  register(ConstantDefaultService, public: true)
  register(InheritedService, public: true)
  register(NilableService, public: true)
  register(ExternalNameService, params: {label: "external"}, public: true)
  register(ContainerAwareService, public: true)
  register(TestModule::RelativeService, public: true)
  register(Crate(Int32), params: {value: 1}, public: true)
  register(Crate(PrivateService), public: true)
  register(CrateConsumer, public: true)
  register(NilParamService, params: {name: nil}, public: true)
  register(CircularService, factory: -> {
    get(CircularService)
  }, public: true)
  register(Collision::Service, public: true)
  register(Collision__Service, public: true)
  register(SplatService, public: true)
  register(NamedOnlyService, public: true)
end

# defined after the container, register_subclasses must still pick it up
class LateHandler < Handler; end

class OtherContainer < Radbas::Container
  register(ConfigService, params: {name: "other"}, public: true)
end

class ChildService
  getter priv

  def initialize(@priv : PrivateService); end
end

class ChildContainer < TestContainer
  register(ConfigService, params: {name: "child"}, public: true)
  register(ChildService, public: true)
end

# a parent's explicit registration beats a child's register_subclasses
abstract class NamedHandler; end

class LabeledHandler < NamedHandler
  getter label

  def initialize(@label : String); end
end

class LabeledParentContainer < Radbas::Container
  register(LabeledHandler, params: {label: "parent"}, public: true)
end

class LabeledChildContainer < LabeledParentContainer
  register_subclasses(NamedHandler, public: true)
end

# defaulted arguments keep their default even when the type is autowired elsewhere
module DefaultModule
  class Logger; end
end

class DefaultLoggerService
  getter logger

  def initialize(@logger : DefaultModule::Logger = DefaultModule::Logger.new); end
end

class AutowiredLoggerService
  getter logger

  def initialize(@logger : DefaultModule::Logger); end
end

class DefaultFirstContainer < Radbas::Container
  autowire(DefaultModule)
  register(DefaultLoggerService, public: true)
  register(AutowiredLoggerService, public: true)
end

class AutowiredFirstContainer < Radbas::Container
  autowire(DefaultModule)
  register(AutowiredLoggerService, public: true)
  register(DefaultLoggerService, public: true)
end

class RegisteredLoggerContainer < Radbas::Container
  register(DefaultModule::Logger, public: true)
  register(DefaultLoggerService, public: true)
end

# generics, inheritance and namespaces
module GenericModule
  class Box(T)
    getter value : T

    def initialize(@value : T); end
  end

  class Item; end

  class BoxConsumer
    getter box

    def initialize(@box : Box(Item)); end
  end

  class Wrapper(T)
    getter box

    def initialize(@box : Box(T)); end
  end

  abstract class BaseRepository(T)
    getter serializer

    def initialize(@serializer : T); end
  end

  class ItemRepository < BaseRepository(Item); end

  abstract class TypedHandler(T); end

  class StringHandler < TypedHandler(String); end

  class GenericHandler(T) < TypedHandler(T); end
end

module ShadowModule
  class Database; end

  module Services
    class Database; end

    class UserService
      getter database

      def initialize(@database : Database); end
    end
  end
end

class GenericContainer < Radbas::Container
  autowire(GenericModule, ShadowModule)
  register(GenericModule::Box(GenericModule::Item), public: true)
  register(GenericModule::BoxConsumer, public: true)
  register(GenericModule::Wrapper(GenericModule::Item), public: true)
  register(GenericModule::ItemRepository, public: true)
  register_subclasses(GenericModule::TypedHandler, public: true)
  register(ShadowModule::Services::UserService, public: true)
end
