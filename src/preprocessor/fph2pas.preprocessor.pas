unit FPH2Pas.Preprocessor;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  EFPH2PasPreprocessor = class(Exception);

  TFPH2PasPreprocessor = class
  private
    FHeaderFileName: string;
    FClangExecutable: string;
    function RunClang: string;
    function ConvertMacrosToPascal(const APreprocessedText: string): string;
  public
    constructor Create(const AHeaderFileName, AClangExecutable: string);
    function Execute: string;
  end;

implementation

uses
  StrUtils, FPH2Pas.Clang;

type
  TMacroKind = (mkObjectLike, mkFunctionLike);

  TTokenKind = (tkIdentifier, tkNumber, tkString, tkChar, tkOperator, tkPunctuation);

  TToken = record
    Kind: TTokenKind;
    Text: string;
  end;

  TTokenArray = array of TToken;

  TMacroDefinition = record
    Name: string;
    Parameters: TStringArray;
    Expression: string;
    OriginalText: string;
    Kind: TMacroKind;
    LineNumber: Integer;
  end;

function StringListToArray(AValues: TStrings): TStringArray;
var
  Index: Integer;
begin
  SetLength(Result, AValues.Count);
  for Index := 0 to AValues.Count - 1 do
    Result[Index] := AValues[Index];
end;

constructor TFPH2PasPreprocessor.Create(const AHeaderFileName,
  AClangExecutable: string);
begin
  inherited Create;
  FHeaderFileName := AHeaderFileName;
  FClangExecutable := Trim(AClangExecutable);
end;

function IsIdentifierStart(const AChar: Char): Boolean;
begin
  Result := (AChar in ['A'..'Z', 'a'..'z', '_']);
end;

function IsIdentifierChar(const AChar: Char): Boolean;
begin
  Result := IsIdentifierStart(AChar) or (AChar in ['0'..'9']);
end;

function IsWhitespace(const AChar: Char): Boolean;
begin
  Result := AChar in [#9, #10, #13, ' '];
end;

function ReadFileNameFromMarker(const ALine: string; out AFileName: string;
  out ALineNumber: Integer): Boolean;
var
  StartPos: SizeInt;
  EndPos: SizeInt;
  Index: SizeInt;
  NumberStart: SizeInt;
begin
  Result := False;
  AFileName := '';
  ALineNumber := 0;
  if (ALine = '') or (ALine[1] <> '#') then
    Exit;

  Index := 2;
  while (Index <= Length(ALine)) and (ALine[Index] = ' ') do
    Inc(Index);
  if (Index > Length(ALine)) or not (ALine[Index] in ['0'..'9']) then
    Exit;
  NumberStart := Index;
  while (Index <= Length(ALine)) and (ALine[Index] in ['0'..'9']) do
    Inc(Index);
  ALineNumber := StrToIntDef(Copy(ALine, NumberStart, Index - NumberStart), 0);
  while (Index <= Length(ALine)) and (ALine[Index] = ' ') do
    Inc(Index);
  if (Index > Length(ALine)) or (ALine[Index] <> '"') then
    Exit;

  StartPos := Pos('"', ALine);
  if StartPos = 0 then
    Exit;

  EndPos := StartPos + 1;
  while EndPos <= Length(ALine) do
  begin
    if ALine[EndPos] = '"' then
    begin
      AFileName := Copy(ALine, StartPos + 1, EndPos - StartPos - 1);
      Exit(AFileName <> '');
    end;
    Inc(EndPos);
  end;
end;

function JoinLines(const AFirstLine, AContinuationLine: string): string;
begin
  Result := TrimRight(Copy(AFirstLine, 1, Length(AFirstLine) - 1));
  if Result <> '' then
    Result := Result + ' ';
  Result := Result + TrimLeft(AContinuationLine);
end;

function ParseMacroParameters(const AText: string): TStringArray;
var
  Parts: TStringList;
  Index: Integer;
begin
  if Trim(AText) = '' then
    Exit(nil);

  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := ',';
    Parts.DelimitedText := AText;
    SetLength(Result, Parts.Count);
    for Index := 0 to Parts.Count - 1 do
      Result[Index] := Trim(Parts[Index]);
  finally
    Parts.Free;
  end;
end;

function ParseDefineLine(const ALine: string; out AMacro: TMacroDefinition): Boolean;
const
  Prefix = '#define ';
var
  Source: string;
  PositionIndex: SizeInt;
  ParameterStart: SizeInt;
  ParameterEnd: SizeInt;
  ParameterText: string;
begin
  Result := False;
  AMacro.Name := '';
  AMacro.Parameters := nil;
  AMacro.Expression := '';
  AMacro.OriginalText := '';
  AMacro.Kind := mkObjectLike;
  AMacro.LineNumber := 0;

  if not StartsText(Prefix, TrimLeft(ALine)) then
    Exit;

  Source := TrimLeft(ALine);
  Delete(Source, 1, Length(Prefix));

  PositionIndex := 1;
  while (PositionIndex <= Length(Source)) and IsIdentifierChar(Source[PositionIndex]) do
    Inc(PositionIndex);

  AMacro.Name := Copy(Source, 1, PositionIndex - 1);
  if AMacro.Name = '' then
    Exit;

  if (PositionIndex <= Length(Source)) and (Source[PositionIndex] = '(') then
  begin
    ParameterStart := PositionIndex;
    ParameterEnd := ParameterStart + 1;
    while (ParameterEnd <= Length(Source)) and (Source[ParameterEnd] <> ')') do
      Inc(ParameterEnd);
    if ParameterEnd > Length(Source) then
      Exit;

    ParameterText := Copy(Source, ParameterStart + 1, ParameterEnd - ParameterStart - 1);
    AMacro.Kind := mkFunctionLike;
    AMacro.Parameters := ParseMacroParameters(ParameterText);
    AMacro.Expression := Trim(Copy(Source, ParameterEnd + 1, MaxInt));
  end
  else
  begin
    while (PositionIndex <= Length(Source)) and IsWhitespace(Source[PositionIndex]) do
      Inc(PositionIndex);
    AMacro.Kind := mkObjectLike;
    AMacro.Expression := Trim(Copy(Source, PositionIndex, MaxInt));
  end;

  AMacro.OriginalText := Trim(ALine);
  Result := True;
end;

function BuildSourceComment(const AFileName: string; ALineNumber: Integer): string;
begin
  if ALineNumber > 0 then
    Result := ' // ' + ExtractFileName(AFileName) + ':' + IntToStr(ALineNumber)
  else
    Result := '';
end;

procedure AlignTrailingComments(ALines: TStrings);
var
  CommentPos: Integer;
  MaxPrefixLength: Integer;
  PrefixText: string;
  CommentText: string;
  Index: Integer;
begin
  MaxPrefixLength := 0;
  for Index := 0 to ALines.Count - 1 do
  begin
    CommentPos := Pos(' // ', ALines[Index]);
    if (CommentPos > 0) and ((CommentPos - 1) > MaxPrefixLength) then
      MaxPrefixLength := CommentPos - 1;
  end;

  if MaxPrefixLength = 0 then
    Exit;

  for Index := 0 to ALines.Count - 1 do
  begin
    CommentPos := Pos(' // ', ALines[Index]);
    if CommentPos = 0 then
      Continue;
    PrefixText := Copy(ALines[Index], 1, CommentPos - 1);
    CommentText := Copy(ALines[Index], CommentPos, MaxInt);
    ALines[Index] := PrefixText + StringOfChar(' ',
      MaxPrefixLength - Length(PrefixText)) + CommentText;
  end;
end;

function StripCComments(const AText: string): string;
type
  TCommentState = (csNormal, csString, csChar, csLineComment, csBlockComment);
var
  Index: SizeInt;
  State: TCommentState;
begin
  Result := '';
  State := csNormal;
  Index := 1;
  while Index <= Length(AText) do
  begin
    case State of
      csNormal:
        begin
          if (AText[Index] = '"') then
          begin
            Result := Result + AText[Index];
            State := csString;
          end
          else if (AText[Index] = '''') then
          begin
            Result := Result + AText[Index];
            State := csChar;
          end
          else if (AText[Index] = '/') and (Index < Length(AText)) and
            (AText[Index + 1] = '/') then
            State := csLineComment
          else if (AText[Index] = '/') and (Index < Length(AText)) and
            (AText[Index + 1] = '*') then
          begin
            State := csBlockComment;
            Inc(Index);
          end
          else
            Result := Result + AText[Index];
        end;
      csString:
        begin
          Result := Result + AText[Index];
          if (AText[Index] = '\') and (Index < Length(AText)) then
          begin
            Inc(Index);
            Result := Result + AText[Index];
          end
          else if AText[Index] = '"' then
            State := csNormal;
        end;
      csChar:
        begin
          Result := Result + AText[Index];
          if (AText[Index] = '\') and (Index < Length(AText)) then
          begin
            Inc(Index);
            Result := Result + AText[Index];
          end
          else if AText[Index] = '''' then
            State := csNormal;
        end;
      csLineComment:
        Break;
      csBlockComment:
        if (AText[Index] = '*') and (Index < Length(AText)) and
          (AText[Index + 1] = '/') then
        begin
          State := csNormal;
          Inc(Index);
        end;
    end;
    Inc(Index);
  end;
  Result := Trim(Result);
end;

function ParseCompoundLiteralValues(const AText: string): TStringArray;
var
  Parts: TStringList;
  Index: Integer;
begin
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := ',';
    Parts.DelimitedText := AText;
    SetLength(Result, Parts.Count);
    for Index := 0 to Parts.Count - 1 do
      Result[Index] := Trim(Parts[Index]);
  finally
    Parts.Free;
  end;
end;

function TryTranslateCompoundLiteral(const AMacro: TMacroDefinition;
  out APascalLine: string): Boolean;
var
  ExpressionText: string;
  OpenParenPos: SizeInt;
  CloseParenPos: SizeInt;
  OpenBracePos: SizeInt;
  CloseBracePos: SizeInt;
  TypeName: string;
  Values: TStringArray;
begin
  Result := False;
  APascalLine := '';
  ExpressionText := StripCComments(AMacro.Expression);
  if not StartsText('CLITERAL(', ExpressionText) then
    Exit;

  OpenParenPos := Pos('(', ExpressionText);
  CloseParenPos := Pos(')', ExpressionText);
  OpenBracePos := Pos('{', ExpressionText);
  CloseBracePos := LastDelimiter('}', ExpressionText);
  if (OpenParenPos = 0) or (CloseParenPos <= OpenParenPos) or
    (OpenBracePos <= CloseParenPos) or (CloseBracePos <= OpenBracePos) then
    Exit;

  TypeName := Trim(Copy(ExpressionText, OpenParenPos + 1, CloseParenPos - OpenParenPos - 1));
  Values := ParseCompoundLiteralValues(
    Copy(ExpressionText, OpenBracePos + 1, CloseBracePos - OpenBracePos - 1));

  if SameText(TypeName, 'Color') and (Length(Values) = 4) then
  begin
    APascalLine := Format(
      '  %s: Color = (r: %s; g: %s; b: %s; a: %s);',
      [AMacro.Name, Values[0], Values[1], Values[2], Values[3]]
    );
    Exit(True);
  end;
end;

function IsLikelyRoutineAliasExpression(const AExpression: string): Boolean;
var
  Index: SizeInt;
  HasLowerCase: Boolean;
begin
  Result := False;
  if AExpression = '' then
    Exit;
  if not IsIdentifierStart(AExpression[1]) then
    Exit;

  HasLowerCase := False;
  for Index := 1 to Length(AExpression) do
  begin
    if not IsIdentifierChar(AExpression[Index]) then
      Exit(False);
    HasLowerCase := HasLowerCase or (AExpression[Index] in ['a'..'z']);
  end;
  Result := HasLowerCase;
end;

procedure AddToken(var ATokens: TTokenArray; const AKind: TTokenKind;
  const AText: string);
var
  Index: SizeInt;
begin
  Index := Length(ATokens);
  SetLength(ATokens, Index + 1);
  ATokens[Index].Kind := AKind;
  ATokens[Index].Text := AText;
end;

function IsHexDigit(const AChar: Char): Boolean;
begin
  Result := AChar in ['0'..'9', 'a'..'f', 'A'..'F'];
end;

function IsOctalDigit(const AChar: Char): Boolean;
begin
  Result := AChar in ['0'..'7'];
end;

function TokenizeCExpression(const AExpression: string): TTokenArray;
var
  Index: SizeInt;
  StartIndex: SizeInt;
  NumberStart: SizeInt;
begin
  Result := nil;
  Index := 1;
  while Index <= Length(AExpression) do
  begin
    if IsWhitespace(AExpression[Index]) then
    begin
      Inc(Index);
      Continue;
    end;

    if IsIdentifierStart(AExpression[Index]) then
    begin
      StartIndex := Index;
      Inc(Index);
      while (Index <= Length(AExpression)) and IsIdentifierChar(AExpression[Index]) do
        Inc(Index);
      AddToken(Result, tkIdentifier, Copy(AExpression, StartIndex, Index - StartIndex));
      Continue;
    end;

    if AExpression[Index] in ['0'..'9'] then
    begin
      NumberStart := Index;
      if (AExpression[Index] = '0') and (Index < Length(AExpression)) and
        (AExpression[Index + 1] in ['x', 'X']) then
      begin
        Inc(Index, 2);
        while (Index <= Length(AExpression)) and IsHexDigit(AExpression[Index]) do
          Inc(Index);
      end
      else
      begin
        Inc(Index);
        while (Index <= Length(AExpression)) and (AExpression[Index] in ['0'..'9']) do
          Inc(Index);

        if (Index <= Length(AExpression)) and (AExpression[Index] = '.') then
        begin
          Inc(Index);
          while (Index <= Length(AExpression)) and (AExpression[Index] in ['0'..'9']) do
            Inc(Index);
        end;

        if (Index <= Length(AExpression)) and (AExpression[Index] in ['e', 'E']) then
        begin
          Inc(Index);
          if (Index <= Length(AExpression)) and (AExpression[Index] in ['+', '-']) then
            Inc(Index);
          while (Index <= Length(AExpression)) and (AExpression[Index] in ['0'..'9']) do
            Inc(Index);
        end;
      end;

      while (Index <= Length(AExpression)) and (AExpression[Index] in ['u', 'U', 'l', 'L', 'f', 'F']) do
        Inc(Index);
      AddToken(Result, tkNumber, Copy(AExpression, NumberStart, Index - NumberStart));
      Continue;
    end;

    if AExpression[Index] = '"' then
    begin
      StartIndex := Index;
      Inc(Index);
      while Index <= Length(AExpression) do
      begin
        if AExpression[Index] = '\' then
          Inc(Index, 2)
        else
        begin
          if AExpression[Index] = '"' then
          begin
            Inc(Index);
            Break;
          end;
          Inc(Index);
        end;
      end;
      AddToken(Result, tkString, Copy(AExpression, StartIndex, Index - StartIndex));
      Continue;
    end;

    if AExpression[Index] = '''' then
    begin
      StartIndex := Index;
      Inc(Index);
      while Index <= Length(AExpression) do
      begin
        if AExpression[Index] = '\' then
          Inc(Index, 2)
        else
        begin
          if AExpression[Index] = '''' then
          begin
            Inc(Index);
            Break;
          end;
          Inc(Index);
        end;
      end;
      AddToken(Result, tkChar, Copy(AExpression, StartIndex, Index - StartIndex));
      Continue;
    end;

    if (Index < Length(AExpression)) and
      ((Copy(AExpression, Index, 2) = '<<') or
       (Copy(AExpression, Index, 2) = '>>') or
       (Copy(AExpression, Index, 2) = '&&') or
       (Copy(AExpression, Index, 2) = '||') or
       (Copy(AExpression, Index, 2) = '<=') or
       (Copy(AExpression, Index, 2) = '>=') or
       (Copy(AExpression, Index, 2) = '==') or
       (Copy(AExpression, Index, 2) = '!=') or
       (Copy(AExpression, Index, 2) = '##') or
       (Copy(AExpression, Index, 2) = '->')) then
    begin
      AddToken(Result, tkOperator, Copy(AExpression, Index, 2));
      Inc(Index, 2);
      Continue;
    end;

    if AExpression[Index] in ['(', ')', '[', ']', '{', '}', ',', '?', ':'] then
      AddToken(Result, tkPunctuation, AExpression[Index])
    else
      AddToken(Result, tkOperator, AExpression[Index]);
    Inc(Index);
  end;
end;

function StripNumberSuffix(const AValue: string): string;
var
  EndIndex: SizeInt;
begin
  Result := AValue;
  EndIndex := Length(Result);
  while (EndIndex > 0) and (Result[EndIndex] in ['u', 'U', 'l', 'L', 'f', 'F']) do
    Dec(EndIndex);
  SetLength(Result, EndIndex);
end;

function IsOctalLiteral(const AValue: string): Boolean;
var
  Index: SizeInt;
begin
  Result := (Length(AValue) > 1) and (AValue[1] = '0');
  if not Result then
    Exit;

  for Index := 2 to Length(AValue) do
    if not IsOctalDigit(AValue[Index]) then
      Exit(False);
end;

function ConvertCNumberLiteral(const AValue: string): string;
var
  Source: string;
begin
  Source := StripNumberSuffix(AValue);
  if StartsText('0x', Source) then
    Exit('$' + Copy(Source, 3, MaxInt));

  if StartsText('0b', Source) then
    Exit('%' + Copy(Source, 3, MaxInt));

  if IsOctalLiteral(Source) then
    Exit('&' + Copy(Source, 2, MaxInt));

  Result := Source;
end;

function EscapePascalStringContent(const AValue: string): string;
begin
  Result := StringReplace(AValue, '''', '''''', [rfReplaceAll]);
end;

function DecodeCEscape(const AText: string; var AIndex: SizeInt; out ACode: Integer): Boolean;
var
  StartIndex: SizeInt;
  Digits: string;
begin
  Result := True;
  Inc(AIndex);
  if AIndex > Length(AText) then
    Exit(False);

  case AText[AIndex] of
    '''': ACode := Ord('''');
    '"': ACode := Ord('"');
    '\': ACode := Ord('\');
    'a': ACode := 7;
    'b': ACode := 8;
    'f': ACode := 12;
    'n': ACode := 10;
    'r': ACode := 13;
    't': ACode := 9;
    'v': ACode := 11;
    'x', 'X':
      begin
        StartIndex := AIndex + 1;
        Inc(AIndex);
        while (AIndex <= Length(AText)) and IsHexDigit(AText[AIndex]) do
          Inc(AIndex);
        Digits := Copy(AText, StartIndex, AIndex - StartIndex);
        if Digits = '' then
          Exit(False);
        ACode := StrToInt('$' + Digits);
        Dec(AIndex);
      end;
    '0'..'7':
      begin
        StartIndex := AIndex;
        while (AIndex <= Length(AText)) and (AIndex < StartIndex + 3) and
          IsOctalDigit(AText[AIndex]) do
          Inc(AIndex);
        Digits := Copy(AText, StartIndex, AIndex - StartIndex);
        ACode := StrToInt('&' + Digits);
        Dec(AIndex);
      end;
  else
    ACode := Ord(AText[AIndex]);
  end;
end;

function CQuotedLiteralToPascalString(const AValue: string): string;
var
  Index: SizeInt;
  CurrentText: string;
  CurrentCode: Integer;
  Parts: TStringList;

  procedure FlushText;
  begin
    if CurrentText = '' then
      Exit;
    Parts.Add('''' + EscapePascalStringContent(CurrentText) + '''');
    CurrentText := '';
  end;
begin
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Index := 2;
    CurrentText := '';
    while Index < Length(AValue) do
    begin
      if AValue[Index] = '\' then
      begin
        FlushText;
        if not DecodeCEscape(AValue, Index, CurrentCode) then
          raise EFPH2PasPreprocessor.CreateFmt('Unsupported escape sequence in %s', [AValue]);
        Parts.Add('#' + IntToStr(CurrentCode));
      end
      else
        CurrentText := CurrentText + AValue[Index];
      Inc(Index);
    end;
    FlushText;

    if Parts.Count = 0 then
      Exit('''''');

    Result := Parts[0];
    for Index := 1 to Parts.Count - 1 do
      Result := Result + ' + ' + Parts[Index];
  finally
    Parts.Free;
  end;
end;

function CCharLiteralToPascal(const AValue: string): string;
var
  Inner: string;
  Index: SizeInt;
  CodePoint: Integer;
begin
  Inner := CQuotedLiteralToPascalString('"' + Copy(AValue, 2, Length(AValue) - 2) + '"');
  if Pos(' + ', Inner) > 0 then
    Exit(IntToStr(0));

  if (Length(Inner) >= 3) and (Inner[1] = '''') then
    Exit('Ord(' + Inner + ')');

  Index := 2;
  if not DecodeCEscape(AValue, Index, CodePoint) then
    raise EFPH2PasPreprocessor.CreateFmt('Unsupported character literal %s', [AValue]);
  Result := IntToStr(CodePoint);
end;

function AppendTokenText(const ACurrent, ATokenText: string): string;
var
  NeedSpace: Boolean;
  LastChar: Char;
  FirstChar: Char;
begin
  if ACurrent = '' then
    Exit(ATokenText);

  LastChar := ACurrent[Length(ACurrent)];
  FirstChar := ATokenText[1];
  NeedSpace := IsIdentifierChar(LastChar) and IsIdentifierChar(FirstChar);
  NeedSpace := NeedSpace or ((LastChar in ['''', '$', '%', '&']) and IsIdentifierChar(FirstChar));
  NeedSpace := NeedSpace or ((LastChar = ')') and IsIdentifierStart(FirstChar));
  NeedSpace := NeedSpace or ((LastChar in ['0'..'9']) and (FirstChar = '('));

  if NeedSpace then
    Result := ACurrent + ' ' + ATokenText
  else
    Result := ACurrent + ATokenText;
end;

function IsNullPointerMacro(const AExpression: string): Boolean;
var
  Compact: string;
begin
  Compact := StringReplace(AExpression, ' ', '', [rfReplaceAll]);
  Compact := StringReplace(Compact, #9, '', [rfReplaceAll]);
  Result := Compact = '(void*)0';
  Result := Result or (Compact = '((void*)0)');
  Result := Result or (Compact = '(void*)NULL');
  Result := Result or (Compact = '((void*)NULL)');
end;

function TranslateOperator(const AOperator: string; out APascalOperator: string): Boolean;
begin
  Result := True;
  case AOperator of
    '<<': APascalOperator := ' shl ';
    '>>': APascalOperator := ' shr ';
    '&&': APascalOperator := ' and ';
    '||': APascalOperator := ' or ';
    '&': APascalOperator := ' and ';
    '|': APascalOperator := ' or ';
    '^': APascalOperator := ' xor ';
    '%': APascalOperator := ' mod ';
    '!': APascalOperator := 'not ';
    '~': APascalOperator := 'not ';
    '!=': APascalOperator := ' <> ';
    '==': APascalOperator := ' = ';
    '##', '->':
      Result := False;
  else
    APascalOperator := AOperator;
  end;
end;

function TranslateCExpression(const AExpression: string; out APascalExpression: string): Boolean;
var
  Tokens: TTokenArray;
  Index: SizeInt;
  TokenText: string;
begin
  APascalExpression := '';
  if Trim(AExpression) = '' then
    Exit(False);

  if IsNullPointerMacro(AExpression) then
  begin
    APascalExpression := 'nil';
    Exit(True);
  end;

  Tokens := TokenizeCExpression(AExpression);
  if Length(Tokens) = 0 then
    Exit(False);

  for Index := 0 to High(Tokens) do
  begin
    TokenText := '';
    case Tokens[Index].Kind of
      tkIdentifier:
        TokenText := Tokens[Index].Text;
      tkNumber:
        TokenText := ConvertCNumberLiteral(Tokens[Index].Text);
      tkString:
        TokenText := CQuotedLiteralToPascalString(Tokens[Index].Text);
      tkChar:
        TokenText := CCharLiteralToPascal(Tokens[Index].Text);
      tkOperator:
        begin
          if not TranslateOperator(Tokens[Index].Text, TokenText) then
            Exit(False);
        end;
      tkPunctuation:
        begin
          TokenText := Tokens[Index].Text;
          if TokenText = ',' then
            TokenText := ', ';
        end;
    end;

    if TokenText = '' then
      Exit(False);
    APascalExpression := AppendTokenText(APascalExpression, TokenText);
  end;

  APascalExpression := Trim(APascalExpression);
  Result := APascalExpression <> '';
end;

function TFPH2PasPreprocessor.RunClang: string;
var
  Arguments: TStringList;
  ClangProcess: TFPH2PasClang;
  HeaderPath: string;
begin
  HeaderPath := ExpandFileName(FHeaderFileName);
  if not FileExists(HeaderPath) then
    raise EFPH2PasPreprocessor.CreateFmt('Header file not found: %s', [HeaderPath]);

  Arguments := TStringList.Create;
  try
    Arguments.Add('-E');
    Arguments.Add('-dD');
    Arguments.Add('-CC');
    Arguments.Add('-x');
    Arguments.Add('c-header');
    Arguments.Add(HeaderPath);
    ClangProcess := TFPH2PasClang.Create(FClangExecutable, StringListToArray(Arguments));
    try
      try
        Result := ClangProcess.Execute;
      except
        on E: EFPH2PasClang do
          raise EFPH2PasPreprocessor.CreateFmt(
            'clang preprocessing failed for %s:%s%s',
            [HeaderPath, LineEnding, Trim(E.Message)]
          );
      end;
    finally
      ClangProcess.Free;
    end;
  finally
    Arguments.Free;
  end;
end;

function TFPH2PasPreprocessor.ConvertMacrosToPascal(
  const APreprocessedText: string): string;
var
  Lines: TStringList;
  Defines: TStringList;
  Constants: TStringList;
  Unsupported: TStringList;
  OutputLines: TStringList;
  TargetFileName: string;
  CurrentFileName: string;
  CurrentSourceLine: Integer;
  MarkerFileName: string;
  MarkerLineNumber: Integer;
  JoinedLine: string;
  CleanExpression: string;
  PascalExpression: string;
  PascalLine: string;
  Macro: TMacroDefinition;
  MacroStartLine: Integer;
  SourceComment: string;
  Index: Integer;
begin
  Lines := TStringList.Create;
  Defines := TStringList.Create;
  Constants := TStringList.Create;
  Unsupported := TStringList.Create;
  OutputLines := TStringList.Create;
  try
    Lines.Text := APreprocessedText;
    TargetFileName := ExpandFileName(FHeaderFileName);
    CurrentFileName := '';
    CurrentSourceLine := 0;

    Index := 0;
    while Index < Lines.Count do
    begin
      if ReadFileNameFromMarker(TrimLeft(Lines[Index]), MarkerFileName, MarkerLineNumber) then
      begin
        if MarkerFileName <> '<built-in>' then
          CurrentFileName := ExpandFileName(MarkerFileName)
        else
          CurrentFileName := MarkerFileName;
        CurrentSourceLine := MarkerLineNumber;
        Inc(Index);
        Continue;
      end;

      if CurrentFileName <> TargetFileName then
      begin
        Inc(Index);
        Continue;
      end;

      JoinedLine := TrimRight(Lines[Index]);
      MacroStartLine := CurrentSourceLine;
      while EndsText('\', JoinedLine) and (Index < Lines.Count - 1) do
      begin
        Inc(Index);
        JoinedLine := JoinLines(JoinedLine, Lines[Index]);
        Inc(CurrentSourceLine);
      end;

      if ParseDefineLine(JoinedLine, Macro) then
      begin
        Macro.LineNumber := MacroStartLine;
        SourceComment := BuildSourceComment(TargetFileName, Macro.LineNumber);
        CleanExpression := StripCComments(Macro.Expression);
        if Macro.Kind = mkFunctionLike then
          Unsupported.Add(Macro.OriginalText + SourceComment)
        else if CleanExpression = '' then
          Defines.Add('{$define ' + Macro.Name + '}' + SourceComment)
        else if TryTranslateCompoundLiteral(Macro, PascalLine) then
          Constants.Add(PascalLine + SourceComment)
        else if IsLikelyRoutineAliasExpression(CleanExpression) then
          Unsupported.Add(Macro.OriginalText + SourceComment)
        else if TranslateCExpression(CleanExpression, PascalExpression) then
          Constants.Add('  ' + Macro.Name + ' = ' + PascalExpression + ';' + SourceComment)
        else
          Unsupported.Add(Macro.OriginalText + SourceComment);
      end;

      Inc(CurrentSourceLine);
      Inc(Index);
    end;

    OutputLines.Add('// Generated from ' + ExtractFileName(TargetFileName));
    if Defines.Count > 0 then
    begin
      AlignTrailingComments(Defines);
      OutputLines.Add('{$macro on}');
      OutputLines.AddStrings(Defines);
      OutputLines.Add('');
    end;

    if Constants.Count > 0 then
    begin
      AlignTrailingComments(Constants);
      OutputLines.Add('const');
      OutputLines.AddStrings(Constants);
      OutputLines.Add('');
    end;

    if Unsupported.Count > 0 then
    begin
      AlignTrailingComments(Unsupported);
      OutputLines.Add('{');
      OutputLines.Add('  Function-like or unsupported macros that still need manual translation:');
      for Index := 0 to Unsupported.Count - 1 do
        OutputLines.Add('  ' + Unsupported[Index]);
      OutputLines.Add('}');
    end;

    Result := TrimRight(OutputLines.Text);
  finally
    OutputLines.Free;
    Unsupported.Free;
    Constants.Free;
    Defines.Free;
    Lines.Free;
  end;
end;

function TFPH2PasPreprocessor.Execute: string;
var
  PreprocessedText: string;
begin
  PreprocessedText := RunClang;
  Result := ConvertMacrosToPascal(PreprocessedText);
end;

end.
