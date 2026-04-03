program fp_h2pas_test_cli;

{$mode objfpc}{$H+}

uses
  Classes, consoletestrunner, fp_h2pas_test_preprocessor, fp_h2pas_test_ast,
  fp_h2pas_test_end_to_end;

type

  { TMyTestRunner }

  TMyTestRunner = class(TTestRunner)
  protected
  // override the protected methods of TTestRunner to customize its behavior
  end;

var
  Application: TMyTestRunner;

begin
  begin
    DefaultRunAllTests:=True;
    DefaultFormat:=fPlain;
    Application := TMyTestRunner.Create(nil);
    Application.Initialize;
    Application.Title := 'FPCUnit Console test runner';
    Application.Run;
    Application.Free;
  end;
end.
