unit fp_h2pas_test_preprocessor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestPreprocessor = class(TTestCase)
  private
    FTestsDir: string;
    function FixtureFileName(const AName: string): string;
    function RunPreprocessor(const AHeaderName: string): string;
  protected
    procedure SetUp; override;
  published
    procedure TranslatesSimpleObjectLikeMacros;
    procedure KeepsUnsupportedMacrosInManualBlock;
    procedure TranslatesDefinesAndTypedConstants;
  end;

implementation

uses
  FPH2Pas.Preprocessor;

function TTestPreprocessor.FixtureFileName(const AName: string): string;
begin
  Result := ExpandFileName(IncludeTrailingPathDelimiter(FTestsDir) + AName);
end;

function TTestPreprocessor.RunPreprocessor(const AHeaderName: string): string;
var
  Preprocessor: TFPH2PasPreprocessor;
begin
  Preprocessor := TFPH2PasPreprocessor.Create(FixtureFileName(AHeaderName), '');
  try
    Result := Preprocessor.Execute;
  finally
    Preprocessor.Free;
  end;
end;

procedure TTestPreprocessor.SetUp;
begin
  FTestsDir := ExpandFileName(IncludeTrailingPathDelimiter(
    ExtractFileDir(ParamStr(0))) + '..' + PathDelim + 'tests');
  AssertTrue('Fixture directory not found: ' + FTestsDir, DirectoryExists(FTestsDir));
end;

procedure TTestPreprocessor.TranslatesSimpleObjectLikeMacros;
var
  Output: string;
begin
  Output := RunPreprocessor('current_features.h');

  AssertTrue('Expected Pascal const section', Pos(LineEnding + 'const' + LineEnding, Output) > 0);
  AssertTrue('Expected macro mode directive for translated defines',
    Pos('{$macro on}', Output) > 0);
  AssertTrue('Expected CURRENT_FEATURES_H define',
    Pos('{$define CURRENT_FEATURES_H}', Output) > 0);
  AssertTrue('Expected API_PUBLIC define',
    Pos('{$define API_PUBLIC}', Output) > 0);
  AssertTrue('Expected numeric macro translation',
    Pos('FOO = 42;', Output) > 0);
  AssertTrue('Expected string macro translation',
    Pos('NAME = ''alice'';', Output) > 0);
  AssertTrue('Expected bitshift macro translation',
    Pos('FLAG_A = (1 shl 0);', Output) > 0);
  AssertTrue('Expected second bitshift macro translation',
    Pos('FLAG_B = (1 shl 1);', Output) > 0);
  AssertTrue('Expected alias macro translation',
    Pos('PRIMARY_BUTTON = BUTTON_LEFT;', Output) > 0);
end;

procedure TTestPreprocessor.KeepsUnsupportedMacrosInManualBlock;
var
  Output: string;
begin
  Output := RunPreprocessor('current_features.h');

  AssertTrue('Expected manual translation block header',
    Pos('Function-like or unsupported macros that still need manual translation:', Output) > 0);
  AssertTrue('Expected CLITERAL helper macro to remain in manual block',
    Pos('#define CLITERAL(type) (type)', Output) > 0);
  AssertTrue('Expected ADD macro to remain in manual block',
    Pos('#define ADD(a,b) ((a)+(b))', Output) > 0);
end;

procedure TTestPreprocessor.TranslatesDefinesAndTypedConstants;
var
  Output: string;
begin
  Output := RunPreprocessor('current_features.h');

  AssertTrue('Expected typed record constant translation',
    Pos('BRAND_COLOR: Color = (r: 10; g: 20; b: 30; a: 255);', Output) > 0);
  AssertTrue('Did not expect CLITERAL helper macro to become a const declaration',
    Pos('CLITERAL =', Output) = 0);
end;

initialization
  RegisterTest(TTestPreprocessor);
end.
