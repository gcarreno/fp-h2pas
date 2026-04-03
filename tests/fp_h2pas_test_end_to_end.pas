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
    function RunCommandCapture(const AExecutable: string;
      const AArguments: array of string; out AOutput: string): Integer;
  protected
    procedure SetUp; override;
  published
    procedure GeneratesAndCompilesAUnit;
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

function TTestEndToEnd.RunCommandCapture(const AExecutable: string;
  const AArguments: array of string; out AOutput: string): Integer;
const
  BufferSize = 4096;
var
  Buffer: array[0..BufferSize - 1] of Byte;
  BytesRead: LongInt;
  Index: Integer;
  OutputStream: TMemoryStream;
  Proc: TProcess;
begin
  AOutput := '';
  Proc := TProcess.Create(nil);
  OutputStream := TMemoryStream.Create;
  try
    Proc.Executable := AExecutable;
    Proc.Options := [poUsePipes, poStderrToOutPut];
    for Index := Low(AArguments) to High(AArguments) do
      Proc.Parameters.Add(AArguments[Index]);

    Proc.Execute;
    repeat
      while Proc.Output.NumBytesAvailable > 0 do
      begin
        BytesRead := Proc.Output.Read(Buffer, SizeOf(Buffer));
        if BytesRead > 0 then
          OutputStream.WriteBuffer(Buffer, BytesRead);
      end;

      if not Proc.Running then
        Break;
      Sleep(10);
    until False;

    while Proc.Output.NumBytesAvailable > 0 do
    begin
      BytesRead := Proc.Output.Read(Buffer, SizeOf(Buffer));
      if BytesRead > 0 then
        OutputStream.WriteBuffer(Buffer, BytesRead);
    end;

    SetLength(AOutput, OutputStream.Size);
    if OutputStream.Size > 0 then
    begin
      OutputStream.Position := 0;
      OutputStream.ReadBuffer(AOutput[1], OutputStream.Size);
    end;

    Result := Proc.ExitStatus;
  finally
    OutputStream.Free;
    Proc.Free;
  end;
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

procedure TTestEndToEnd.GeneratesAndCompilesAUnit;
var
  CompileOutput: string;
  GeneratedOutput: string;
  GeneratedSource: TStringList;
  GeneratedUnitFileName: string;
  ExitCode: Integer;
begin
  GeneratedUnitFileName := IncludeTrailingPathDelimiter(GetTempDir) +
    'fp_h2pas_current_features_generated.pas';
  DeleteFile(GeneratedUnitFileName);
  try
    ExitCode := RunCommandCapture(BinaryFileName('fp_h2pas'),
      ['--lib-name=customlib', '--output=' + GeneratedUnitFileName,
       FixtureFileName('current_features.h')], GeneratedOutput);
    AssertEquals('CLI execution failed: ' + GeneratedOutput, 0, ExitCode);
    AssertTrue('Generated unit was not created', FileExists(GeneratedUnitFileName));

    GeneratedSource := TStringList.Create;
    try
      GeneratedSource.LoadFromFile(GeneratedUnitFileName);
      AssertTrue('Expected unit name based on output filename',
        Pos('unit fp_h2pas_current_features_generated;', GeneratedSource.Text) > 0);
      AssertTrue('Expected custom library name in generated output',
        Pos('external ''customlib'' name ''add'';', GeneratedSource.Text) > 0);
      AssertTrue('Expected translated typed constant in generated output',
        Pos('BRAND_COLOR: Color = (r: 10; g: 20; b: 30; a: 255);', GeneratedSource.Text) > 0);
    finally
      GeneratedSource.Free;
    end;

    ExitCode := RunCommandCapture('fpc', [GeneratedUnitFileName], CompileOutput);
    AssertEquals('Generated unit failed to compile: ' + CompileOutput, 0, ExitCode);
  finally
    DeleteFile(GeneratedUnitFileName);
    DeleteFile(ChangeFileExt(GeneratedUnitFileName, '.o'));
    DeleteFile(ChangeFileExt(GeneratedUnitFileName, '.ppu'));
  end;
end;

initialization
  RegisterTest(TTestEndToEnd);
end.
