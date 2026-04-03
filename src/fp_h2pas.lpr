program fp_h2pas;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Classes, SysUtils, CustApp, FPH2Pas.Preprocessor, FPH2Pas.AST
  { you can add units after this };

type

  { TH2Pas }

  TH2Pas = class(TCustomApplication)
  protected
    procedure DoRun; override;
  public
    constructor Create(TheOwner: TComponent); override;
    destructor Destroy; override;
    procedure WriteHelp; virtual;
  end;

{ TH2Pas }

function MakePascalUnitName(const AFileName: string): string;
var
  BaseName: string;
  Index: Integer;
begin
  BaseName := ChangeFileExt(ExtractFileName(AFileName), '');
  if BaseName = '' then
    BaseName := 'generated_unit';

  for Index := 1 to Length(BaseName) do
    if not (BaseName[Index] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then
      BaseName[Index] := '_';

  if not (BaseName[1] in ['A'..'Z', 'a'..'z', '_']) then
    BaseName := 'unit_' + BaseName;

  Result := BaseName;
end;

function BuildUnitSource(const AUnitName, APreprocessorOutput,
  AASTOutput: string): string;
begin
  Result :=
    'unit ' + AUnitName + ';' + LineEnding + LineEnding +
    '{$mode objfpc}{$H+}' + LineEnding + LineEnding +
    'interface' + LineEnding + LineEnding +
    'uses' + LineEnding +
    '  ctypes;';

  if Trim(AASTOutput) <> '' then
    Result := Result + LineEnding + LineEnding + TrimRight(AASTOutput);

  if Trim(APreprocessorOutput) <> '' then
    Result := Result + LineEnding + LineEnding + TrimRight(APreprocessorOutput);

  Result := Result + LineEnding + LineEnding +
    'implementation' + LineEnding + LineEnding +
    'end.' + LineEnding;
end;

procedure TH2Pas.DoRun;
var
  ErrorMsg: String;
  HeaderFileName: string;
  OutputFileName: string;
  GeneratedUnitName: string;
  GeneratedSource: string;
  ClangExecutable: string;
  LibraryName: string;
  PreprocessorOutput: string;
  ASTOutput: string;
  Preprocessor: TFPH2PasPreprocessor;
  AST: TFPH2PasAST;
  NonOptions: TStringArray;
begin
  // quick check parameters
  ErrorMsg:=CheckOptions('ho:', ['help', 'clang:', 'output:', 'lib-name:']);
  if ErrorMsg<>'' then begin
    WriteLn(ErrOutput, ErrorMsg);
    ExitCode := 1;
    Terminate;
    Exit;
  end;

  // parse parameters
  if HasOption('h', 'help') then begin
    WriteHelp;
    Terminate;
    Exit;
  end;

  ClangExecutable := GetOptionValue('clang');
  OutputFileName := GetOptionValue('o', 'output');
  LibraryName := GetOptionValue('lib-name');
  NonOptions := GetNonOptions('ho:', ['help', 'clang:', 'output:', 'lib-name:']);
  if Length(NonOptions) > 1 then
  begin
    WriteLn(ErrOutput, 'Unexpected extra argument: ', NonOptions[1]);
    ExitCode := 1;
    Terminate;
    Exit;
  end;

  if Length(NonOptions) = 1 then
    HeaderFileName := NonOptions[0]
  else
    HeaderFileName := '';

  if HeaderFileName = '' then
  begin
    WriteLn(ErrOutput, 'Missing input header file.');
    WriteHelp;
    ExitCode := 1;
    Terminate;
    Exit;
  end;

  if not FileExists(HeaderFileName) then
  begin
    WriteLn(ErrOutput, 'Input file not found: ', ExpandFileName(HeaderFileName));
    ExitCode := 1;
    Terminate;
    Exit;
  end;

  if OutputFileName <> '' then
    GeneratedUnitName := MakePascalUnitName(OutputFileName)
  else
    GeneratedUnitName := MakePascalUnitName(HeaderFileName);

  Preprocessor := TFPH2PasPreprocessor.Create(HeaderFileName, ClangExecutable);
  AST := TFPH2PasAST.Create(HeaderFileName, ClangExecutable, LibraryName);
  try
    try
      PreprocessorOutput := Preprocessor.Execute;
      ASTOutput := AST.Execute;
      GeneratedSource := BuildUnitSource(GeneratedUnitName, PreprocessorOutput, ASTOutput);
      if OutputFileName <> '' then
        with TStringList.Create do
          try
            Text := GeneratedSource;
            SaveToFile(OutputFileName);
          finally
            Free;
          end;
    except
      on E: Exception do
      begin
        WriteLn(ErrOutput, E.Message);
        ExitCode := 1;
        Terminate;
        Exit;
      end;
    end;
  finally
    AST.Free;
    Preprocessor.Free;
  end;

  if OutputFileName = '' then
    Write(GeneratedSource);
  Terminate;
end;

constructor TH2Pas.Create(TheOwner: TComponent);
begin
  inherited Create(TheOwner);
  StopOnException:=True;
end;

destructor TH2Pas.Destroy;
begin
  inherited Destroy;
end;

procedure TH2Pas.WriteHelp;
begin
  writeln('Usage: ', ExeName, ' [options] <header-file>');
  writeln('  -h, --help  show this help');
  writeln('  -o <file>, --output=<file>  write the generated unit to a file');
  writeln('  --lib-name=<name>  override the external library name in emitted declarations');
  writeln('  --clang=<path>  use a custom clang executable');
  writeln('  <header-file> preprocess a C header, then extract a filtered AST,');
  writeln('                and emit a compilable Pascal unit');
end;

var
  Application: TH2Pas;
begin
  Application:=TH2Pas.Create(nil);
  Application.Title:='H2Pas';
  Application.Run;
  Application.Free;
end.
