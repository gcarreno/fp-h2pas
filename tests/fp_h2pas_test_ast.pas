unit fp_h2pas_test_ast;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestAST = class(TTestCase)
  private
    FTestsDir: string;
    function FixtureFileName(const AName: string): string;
    function RunAST(const AHeaderName: string; const ALibraryName: string = ''): string;
  protected
    procedure SetUp; override;
  published
    procedure GeneratesCoreTypesAndPointers;
    procedure GeneratesArraysCallbacksAndEscapedIdentifiers;
    procedure UsesCustomLibraryNameInExternalDeclarations;
  end;

implementation

uses
  FPH2Pas.AST;

function TTestAST.FixtureFileName(const AName: string): string;
begin
  Result := ExpandFileName(IncludeTrailingPathDelimiter(FTestsDir) + AName);
end;

function TTestAST.RunAST(const AHeaderName: string;
  const ALibraryName: string): string;
var
  AST: TFPH2PasAST;
begin
  AST := TFPH2PasAST.Create(FixtureFileName(AHeaderName), '', ALibraryName);
  try
    Result := AST.Execute;
  finally
    AST.Free;
  end;
end;

procedure TTestAST.SetUp;
begin
  FTestsDir := ExpandFileName(IncludeTrailingPathDelimiter(
    ExtractFileDir(ParamStr(0))) + '..' + PathDelim + 'tests');
  AssertTrue('Fixture directory not found: ' + FTestsDir, DirectoryExists(FTestsDir));
end;

procedure TTestAST.GeneratesCoreTypesAndPointers;
var
  Output: string;
begin
  Output := RunAST('current_features.h');

  AssertTrue('Expected typedef alias translation',
    Pos('MyInt = cint;', Output) > 0);
  AssertTrue('Expected string pointer typedef translation',
    Pos('NamePtr = PChar;', Output) > 0);
  AssertTrue('Expected opaque record stub',
    Pos('Opaque = record end;', Output) > 0);
  AssertTrue('Expected opaque pointer aliases',
    Pos('PPOpaque = ^POpaque;', Output) > 0);
  AssertTrue('Expected record typedef translation',
    Pos('Point = record', Output) > 0);
  AssertTrue('Expected enum translation',
    Pos('Button = (', Output) > 0);
end;

procedure TTestAST.GeneratesArraysCallbacksAndEscapedIdentifiers;
var
  Output: string;
begin
  Output := RunAST('current_features.h');

  AssertTrue('Expected fixed-size array field translation',
    Pos('values: array[0..3] of cfloat;', Output) > 0);
  AssertTrue('Expected Pascal keyword field escaping',
    Pos('&type: cint;', Output) > 0);
  AssertTrue('Expected callback typedef translation',
    Pos('OnValueChanged = procedure(arg1: cint; arg2: PChar); cdecl;', Output) > 0);
  AssertTrue('Expected pointer-to-pointer parameter translation',
    Pos('context: PPOpaque', Output) > 0);
  AssertTrue('Expected escaped keyword parameter translation',
    Pos('procedure configure_holder(holder: PKeywordArrayHolder; &type: cint);', Output) > 0);
end;

procedure TTestAST.UsesCustomLibraryNameInExternalDeclarations;
var
  Output: string;
begin
  Output := RunAST('current_features.h', 'customlib');

  AssertTrue('Expected custom library name in function declaration',
    Pos('external ''customlib'' name ''add'';', Output) > 0);
  AssertTrue('Expected custom library name in procedure declaration',
    Pos('external ''customlib'' name ''install_callback'';', Output) > 0);
  AssertTrue('Did not expect default library name when override is provided',
    Pos('external ''current_features'' name ''add'';', Output) = 0);
end;

initialization
  RegisterTest(TTestAST);
end.
