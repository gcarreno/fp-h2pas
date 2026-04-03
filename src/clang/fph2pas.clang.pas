unit FPH2Pas.Clang;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  EFPH2PasClang = class(Exception);

  TFPH2PasClang = class
  private
    FExecutable: string;
    FArguments: TStringArray;
    function IsPathLike(const AValue: string): Boolean;
    function IsExecutableFile(const AFileName: string): Boolean;
    function BuildSearchDiagnostics(APathsTried: TStrings;
      const AFailureReason: string): string;
    function ResolveFromPATH(const AExecutableName: string;
      APathsTried: TStrings): string;
    function ResolveExecutable: string;
  public
    constructor Create(const AExecutable: string; const AArguments: array of string);
    function Execute: string;
  end;

implementation

uses
  Process, StrUtils
  {$IFDEF UNIX}
  , BaseUnix
  {$ENDIF}
  ;

constructor TFPH2PasClang.Create(const AExecutable: string;
  const AArguments: array of string);
var
  Index: Integer;
begin
  inherited Create;
  FExecutable := Trim(AExecutable);
  SetLength(FArguments, Length(AArguments));
  for Index := Low(AArguments) to High(AArguments) do
    FArguments[Index] := AArguments[Index];
end;

function TFPH2PasClang.IsPathLike(const AValue: string): Boolean;
begin
  Result := (Pos(PathDelim, AValue) > 0) or StartsText('.' + PathDelim, AValue) or
    StartsText('..' + PathDelim, AValue);
end;

function TFPH2PasClang.IsExecutableFile(const AFileName: string): Boolean;
begin
  Result := FileExists(AFileName) and (not DirectoryExists(AFileName));
  if not Result then
    Exit;
  {$IFDEF UNIX}
  Result := fpAccess(PChar(AFileName), X_OK) = 0;
  {$ENDIF}
end;

function TFPH2PasClang.BuildSearchDiagnostics(APathsTried: TStrings;
  const AFailureReason: string): string;
var
  Index: Integer;
begin
  Result := 'Unable to locate a reachable clang executable.' + LineEnding;
  if FExecutable <> '' then
    Result := Result + 'Requested clang path: ' + FExecutable + LineEnding
  else
    Result := Result + 'Requested clang path: <default search for "clang">' + LineEnding;

  Result := Result + 'Reason: ' + AFailureReason + LineEnding;
  Result := Result + 'Paths tried:' + LineEnding;
  if APathsTried.Count = 0 then
    Result := Result + '  - <none>' + LineEnding
  else
    for Index := 0 to APathsTried.Count - 1 do
      Result := Result + '  - ' + APathsTried[Index] + LineEnding;

  Result := Result + 'Current PATH:' + LineEnding;
  Result := Result + '  ' + GetEnvironmentVariable('PATH') + LineEnding;
  Result := Result + 'You can install clang or pass a custom executable path with --clang=/path/to/clang.';
end;

function TFPH2PasClang.ResolveFromPATH(const AExecutableName: string;
  APathsTried: TStrings): string;
var
  SearchPaths: TStringList;
  Candidate: string;
  PathEntry: string;
  Index: Integer;
begin
  Result := '';
  SearchPaths := TStringList.Create;
  try
    SearchPaths.StrictDelimiter := True;
    SearchPaths.Delimiter := PathSeparator;
    SearchPaths.DelimitedText := GetEnvironmentVariable('PATH');
    for Index := 0 to SearchPaths.Count - 1 do
    begin
      PathEntry := SearchPaths[Index];
      if PathEntry = '' then
        PathEntry := GetCurrentDir;
      Candidate := ExpandFileName(IncludeTrailingPathDelimiter(PathEntry) + AExecutableName);
      APathsTried.Add(Candidate);
      if IsExecutableFile(Candidate) then
        Exit(Candidate);
    end;
  finally
    SearchPaths.Free;
  end;
end;

function TFPH2PasClang.ResolveExecutable: string;
var
  PathsTried: TStringList;
  Candidate: string;
  FailureReason: string;
begin
  PathsTried := TStringList.Create;
  try
    if FExecutable <> '' then
    begin
      if IsPathLike(FExecutable) then
      begin
        Candidate := ExpandFileName(FExecutable);
        PathsTried.Add(Candidate);
        if IsExecutableFile(Candidate) then
          Exit(Candidate);

        if not FileExists(Candidate) then
          FailureReason := 'the custom clang path does not exist'
        else if DirectoryExists(Candidate) then
          FailureReason := 'the custom clang path points to a directory'
        else
          FailureReason := 'the custom clang path exists but is not executable';
        raise EFPH2PasClang.Create(BuildSearchDiagnostics(PathsTried, FailureReason));
      end;

      Candidate := ResolveFromPATH(FExecutable, PathsTried);
      if Candidate <> '' then
        Exit(Candidate);

      FailureReason := 'the requested clang name was not found in PATH';
      raise EFPH2PasClang.Create(BuildSearchDiagnostics(PathsTried, FailureReason));
    end;

    Candidate := ResolveFromPATH('clang', PathsTried);
    if Candidate <> '' then
      Exit(Candidate);

    FailureReason := 'no clang executable named "clang" was found in PATH';
    raise EFPH2PasClang.Create(BuildSearchDiagnostics(PathsTried, FailureReason));
  finally
    PathsTried.Free;
  end;
end;

function TFPH2PasClang.Execute: string;
const
  BufferSize = 4096;
var
  Buffer: array[0..BufferSize - 1] of Byte;
  BytesRead: LongInt;
  Index: Integer;
  OutputStream: TMemoryStream;
  ProcessHandle: TProcess;
begin
  ProcessHandle := TProcess.Create(nil);
  OutputStream := TMemoryStream.Create;
  try
    ProcessHandle.Executable := ResolveExecutable;
    ProcessHandle.Options := [poUsePipes, poStderrToOutPut];
    for Index := Low(FArguments) to High(FArguments) do
      ProcessHandle.Parameters.Add(FArguments[Index]);

    ProcessHandle.Execute;
    repeat
      while ProcessHandle.Output.NumBytesAvailable > 0 do
      begin
        BytesRead := ProcessHandle.Output.Read(Buffer, SizeOf(Buffer));
        if BytesRead > 0 then
          OutputStream.WriteBuffer(Buffer, BytesRead);
      end;

      if not ProcessHandle.Running then
        Break;
      Sleep(10);
    until False;

    while ProcessHandle.Output.NumBytesAvailable > 0 do
    begin
      BytesRead := ProcessHandle.Output.Read(Buffer, SizeOf(Buffer));
      if BytesRead > 0 then
        OutputStream.WriteBuffer(Buffer, BytesRead);
    end;

    SetLength(Result, OutputStream.Size);
    if OutputStream.Size > 0 then
    begin
      OutputStream.Position := 0;
      OutputStream.ReadBuffer(Result[1], OutputStream.Size);
    end;

    if ProcessHandle.ExitStatus <> 0 then
      raise EFPH2PasClang.Create(Trim(Result));
  finally
    OutputStream.Free;
    ProcessHandle.Free;
  end;
end;

end.
