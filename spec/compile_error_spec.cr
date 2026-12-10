require "./spec_helper"

# compiles a fixture from spec/compile_errors and returns the compiler output
private def compile_error(fixture : String) : String
  path = File.join(__DIR__, "compile_errors", "#{fixture}.cr")
  output = IO::Memory.new
  status = Process.run(
    ENV["CRYSTAL"]? || "crystal",
    ["build", "--no-codegen", "--no-color", path],
    output: output,
    error: output,
  )
  fail "expected #{fixture} not to compile" if status.success?
  output.to_s
end

describe "compile errors" do
  {
    "unresolvable_type"                => "[container:register] Missing could not be resolved",
    "abstract_without_factory"         => "[container:register] abstract A must be registered with a factory",
    "params_and_factory"               => "[container:register] S can not have both params and factory",
    "factory_arity"                    => "[container:register] factory proc for S must not take arguments",
    "unknown_param"                    => "[container:build] unknown param b for S",
    "multiple_constructors"            => "[container:build] S has multiple constructors",
    "not_autowired"                    => "[container:build] S uses D which is neither registered nor in autowire path",
    "register_subclasses_not_abstract" => "[container:register_subclasses] P must be abstract",
    "typed_splat"                      => "[container:build] S has a typed splat argument *deps",
    "object_argument"                  => "[container:build] S uses Object which is neither registered nor in autowire path",
    "private_get"                      => "protected method 'get' called for C",
    "unregistered_get"                 => "[container:get] P is not registered in C",
    "other_container_get"              => "[container:get] D is not registered in C",
  }.each do |fixture, message|
    it "reports #{fixture.tr("_", " ")}" do
      compile_error(fixture).should contain message
    end
  end
end
