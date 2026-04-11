unit fp_h2pas_test_end_to_end;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestEndToEnd = class(TTestCase)
  private
    FRepoRoot: string;
    FTestsDir: string;
    FBinDir: string;
    function FixtureFileName(const AName: string): string;
    function BinaryFileName(const AName: string): string;
  protected
    procedure SetUp; override;
  published
    procedure GeneratesAUnit;
  end;

implementation

uses
  Process;

function TTestEndToEnd.FixtureFileName(const AName: string): string;
begin
  Result := ExpandFileName(IncludeTrailingPathDelimiter(FTestsDir) + AName);
end;

function TTestEndToEnd.BinaryFileName(const AName: string): string;
begin
  Result := ExpandFileName(IncludeTrailingPathDelimiter(FBinDir) + AName);
end;

procedure TTestEndToEnd.SetUp;
begin
  FBinDir := ExpandFileName(ExtractFileDir(ParamStr(0)));
  FRepoRoot := ExpandFileName(IncludeTrailingPathDelimiter(FBinDir) + '..');
  FTestsDir := ExpandFileName(IncludeTrailingPathDelimiter(FRepoRoot) + 'tests');
  AssertTrue('Test fixture directory not found: ' + FTestsDir, DirectoryExists(FTestsDir));
  AssertTrue('Main binary not found: ' + BinaryFileName('fp_h2pas'),
    FileExists(BinaryFileName('fp_h2pas')));
end;

procedure TTestEndToEnd.GeneratesAUnit;
var
  GeneratedOutput: string;
  GeneratedSource: TStringList;
  GeneratedUnitFileName: string;
  CommandSucceeded: Boolean;
begin
  GeneratedUnitFileName := IncludeTrailingPathDelimiter(GetTempDir) +
    'fp_h2pas_current_features_generated.pas';
  DeleteFile(GeneratedUnitFileName);
  try
    CommandSucceeded := RunCommand(BinaryFileName('fp_h2pas'),
      ['--lib-name=customlib', '--output=' + GeneratedUnitFileName,
       FixtureFileName('current_features.h')], GeneratedOutput);
    AssertTrue('CLI execution failed: ' + GeneratedOutput, CommandSucceeded);
    AssertTrue('Generated unit was not created', FileExists(GeneratedUnitFileName));

    GeneratedSource := TStringList.Create;
    try
      GeneratedSource.LoadFromFile(GeneratedUnitFileName);
      AssertTrue('Expected unit name based on output filename',
        Pos('unit fp_h2pas_current_features_generated;', GeneratedSource.Text) > 0);
      AssertTrue('Expected custom library name in generated output',
        Pos('external ''customlib'' name ''add'';', GeneratedSource.Text) > 0);
      AssertTrue('Did not expect raylib-specific CLITERAL translation in generated output',
        Pos('BRAND_COLOR', GeneratedSource.Text) = 0);
    finally
      GeneratedSource.Free;
    end;
  finally
    DeleteFile(GeneratedUnitFileName);
  end;
end;

initialization
  RegisterTest(TTestEndToEnd);
end.
