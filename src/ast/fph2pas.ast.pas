unit FPH2Pas.AST;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  EFPH2PasAST = class(Exception);

  TFPH2PasAST = class
  private
    FHeaderFileName: string;
    FClangExecutable: string;
    FLibraryName: string;
    function RunClang: string;
    function FilterAST(const ARawASTText: string): string;
    function ConvertASTToPascal(const AFilteredASTText: string): string;
  public
    constructor Create(const AHeaderFileName, AClangExecutable: string;
      const ALibraryName: string = '');
    function Execute: string;
  end;

implementation

uses
  StrUtils, fpjson, jsonparser, FPH2Pas.Clang;

constructor TFPH2PasAST.Create(const AHeaderFileName, AClangExecutable: string;
  const ALibraryName: string);
begin
  inherited Create;
  FHeaderFileName := AHeaderFileName;
  FClangExecutable := Trim(AClangExecutable);
  FLibraryName := Trim(ALibraryName);
end;

function GetObjectValue(AObject: TJSONObject; const AName: string): TJSONData;
var
  Index: Integer;
begin
  Result := nil;
  if AObject = nil then
    Exit;

  Index := AObject.IndexOfName(AName);
  if Index >= 0 then
    Result := AObject.Items[Index];
end;

function GetObjectString(AObject: TJSONObject; const AName: string): string;
var
  Data: TJSONData;
begin
  Result := '';
  Data := GetObjectValue(AObject, AName);
  if (Data <> nil) and (Data.JSONType in [jtString, jtNumber]) then
    Result := Data.AsString;
end;

function GetObjectBoolean(AObject: TJSONObject; const AName: string): Boolean;
var
  Data: TJSONData;
begin
  Result := False;
  Data := GetObjectValue(AObject, AName);
  if (Data <> nil) and (Data.JSONType = jtBoolean) then
    Result := Data.AsBoolean;
end;

function GetObjectInteger(AObject: TJSONObject; const AName: string): Integer;
var
  Data: TJSONData;
begin
  Result := 0;
  Data := GetObjectValue(AObject, AName);
  if (Data <> nil) and (Data.JSONType in [jtNumber, jtString]) then
    Result := StrToIntDef(Data.AsString, 0);
end;

function GetObjectObject(AObject: TJSONObject; const AName: string): TJSONObject;
var
  Data: TJSONData;
begin
  Result := nil;
  Data := GetObjectValue(AObject, AName);
  if (Data <> nil) and (Data.JSONType = jtObject) then
    Result := TJSONObject(Data);
end;

function GetObjectArray(AObject: TJSONObject; const AName: string): TJSONArray;
var
  Data: TJSONData;
begin
  Result := nil;
  Data := GetObjectValue(AObject, AName);
  if (Data <> nil) and (Data.JSONType = jtArray) then
    Result := TJSONArray(Data);
end;

function HasSourceLocation(ANode: TJSONObject): Boolean;
var
  LocObject: TJSONObject;
begin
  LocObject := GetObjectObject(ANode, 'loc');
  Result := (GetObjectInteger(LocObject, 'line') > 0) or
    (GetObjectInteger(LocObject, 'offset') > 0);
end;

function ExtractNodeFileName(ANode: TJSONObject): string;
var
  LocObject: TJSONObject;
  RangeObject: TJSONObject;
  BeginObject: TJSONObject;
  EndObject: TJSONObject;
begin
  Result := '';
  LocObject := GetObjectObject(ANode, 'loc');
  Result := GetObjectString(LocObject, 'file');
  if Result <> '' then
    Exit(ExpandFileName(Result));

  RangeObject := GetObjectObject(ANode, 'range');
  BeginObject := GetObjectObject(RangeObject, 'begin');
  Result := GetObjectString(BeginObject, 'file');
  if Result <> '' then
    Exit(ExpandFileName(Result));

  EndObject := GetObjectObject(RangeObject, 'end');
  Result := GetObjectString(EndObject, 'file');
  if Result <> '' then
    Exit(ExpandFileName(Result));
end;

function GetNodeLocationObject(ANode: TJSONObject): TJSONObject;
begin
  Result := GetObjectObject(ANode, 'loc');
  if (Result <> nil) and
    ((GetObjectInteger(Result, 'line') > 0) or (GetObjectInteger(Result, 'col') > 0)) then
    Exit;

  Result := GetObjectObject(GetObjectObject(ANode, 'range'), 'begin');
end;

function ExtractNodeLine(ANode: TJSONObject): Integer;
begin
  Result := GetObjectInteger(GetNodeLocationObject(ANode), 'line');
end;

function ExtractNodeColumn(ANode: TJSONObject): Integer;
begin
  Result := GetObjectInteger(GetNodeLocationObject(ANode), 'col');
end;

procedure AddSourceLocation(AObject, ANode: TJSONObject);
var
  LineNumber: Integer;
  ColumnNumber: Integer;
begin
  if (AObject = nil) or (ANode = nil) then
    Exit;

  LineNumber := ExtractNodeLine(ANode);
  ColumnNumber := ExtractNodeColumn(ANode);
  if LineNumber > 0 then
    AObject.Add('line', LineNumber);
  if ColumnNumber > 0 then
    AObject.Add('col', ColumnNumber);
end;

function BuildSourceComment(const AHeaderDisplayName: string;
  AObject: TJSONObject): string;
var
  LineNumber: Integer;
  ColumnNumber: Integer;
begin
  Result := '';
  if AObject = nil then
    Exit;

  LineNumber := GetObjectInteger(AObject, 'line');
  if LineNumber <= 0 then
    Exit;

  ColumnNumber := GetObjectInteger(AObject, 'col');
  Result := ' // ' + AHeaderDisplayName + ':' + IntToStr(LineNumber);
  if ColumnNumber > 0 then
    Result := Result + ':' + IntToStr(ColumnNumber);
end;

function EscapePascalIdentifier(const AName: string): string;
const
  ReservedWords: array[0..58] of string = (
    'and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const', 'constructor',
    'destructor', 'dispinterface', 'div', 'do', 'downto', 'else', 'end', 'except',
    'exports', 'file', 'finalization', 'finally', 'for', 'function', 'goto', 'if',
    'implementation', 'in', 'inherited', 'initialization', 'inline', 'interface',
    'is', 'label', 'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'out',
    'packed', 'procedure', 'program', 'property', 'raise', 'record', 'repeat',
    'resourcestring', 'set', 'shl', 'shr', 'then', 'threadvar', 'to', 'type',
    'unit', 'until', 'uses'
  );
var
  Index: Integer;
  LowerName: string;
begin
  Result := AName;
  if Result = '' then
    Exit;

  LowerName := LowerCase(Result);
  for Index := Low(ReservedWords) to High(ReservedWords) do
    if LowerName = ReservedWords[Index] then
      Exit('&' + Result);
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

function NodeBelongsToHeader(ANode: TJSONObject; const AHeaderFileName: string): Boolean;
var
  NodeFileName: string;
begin
  NodeFileName := ExtractNodeFileName(ANode);
  if NodeFileName <> '' then
    Exit(CompareText(NodeFileName, AHeaderFileName) = 0);

  Result := HasSourceLocation(ANode) and (not GetObjectBoolean(ANode, 'isImplicit'));
end;

function GetTypeQualType(ANode: TJSONObject): string;
begin
  Result := GetObjectString(GetObjectObject(ANode, 'type'), 'qualType');
end;

function ExtractFunctionResultType(const AQualType: string): string;
var
  PositionIndex: SizeInt;
begin
  PositionIndex := Pos('(', AQualType);
  if PositionIndex > 0 then
    Result := Trim(Copy(AQualType, 1, PositionIndex - 1))
  else
    Result := Trim(AQualType);
end;

function NormalizeCType(const ATypeName: string): string;
var
  ResultType: string;
begin
  ResultType := Trim(ATypeName);
  ResultType := StringReplace(ResultType, 'const ', '', [rfReplaceAll]);
  ResultType := StringReplace(ResultType, 'volatile ', '', [rfReplaceAll]);
  ResultType := StringReplace(ResultType, 'restrict ', '', [rfReplaceAll]);
  ResultType := StringReplace(ResultType, 'struct ', '', [rfReplaceAll]);
  ResultType := StringReplace(ResultType, 'enum ', '', [rfReplaceAll]);
  ResultType := StringReplace(ResultType, '  ', ' ', [rfReplaceAll]);
  Result := Trim(ResultType);
end;

function BuildPointerAliasDefinition(const ATypeName: string): string;
begin
  Result := '  P' + ATypeName + ' = ^' + ATypeName + ';';
end;

function BuildPointerPointerAliasDefinition(const ATypeName: string): string;
begin
  Result := '  PP' + ATypeName + ' = ^P' + ATypeName + ';';
end;

function ParseTrailingArrayLength(var ATypeName: string; out ALength: Integer): Boolean;
var
  OpenBracketPos: SizeInt;
  LengthText: string;
begin
  Result := False;
  ALength := 0;
  ATypeName := Trim(ATypeName);
  if (ATypeName = '') or (ATypeName[Length(ATypeName)] <> ']') then
    Exit;

  OpenBracketPos := LastDelimiter('[', ATypeName);
  if OpenBracketPos = 0 then
    Exit;

  LengthText := Trim(Copy(ATypeName, OpenBracketPos + 1,
    Length(ATypeName) - OpenBracketPos - 1));
  ALength := StrToIntDef(LengthText, -1);
  if ALength < 0 then
    Exit;

  ATypeName := Trim(Copy(ATypeName, 1, OpenBracketPos - 1));
  Result := True;
end;

function MapBaseCTypeToPascal(const ATypeName: string): string;
var
  TypeName: string;
begin
  TypeName := NormalizeCType(ATypeName);
  if (TypeName = '_Bool') or (TypeName = 'bool') then
    Exit('Boolean');
  if SameText(TypeName, 'va_list') or SameText(TypeName, '__builtin_va_list') or
    SameText(TypeName, '__va_list_tag') or SameText(TypeName, '__gnuc_va_list') then
    Exit('Pointer');
  if TypeName = 'void' then
    Exit('Pointer');
  if TypeName = 'char' then
    Exit('cchar');
  if TypeName = 'signed char' then
    Exit('cschar');
  if TypeName = 'unsigned char' then
    Exit('cuchar');
  if TypeName = 'short' then
    Exit('cshort');
  if TypeName = 'unsigned short' then
    Exit('cushort');
  if TypeName = 'int' then
    Exit('cint');
  if TypeName = 'unsigned int' then
    Exit('cuint');
  if TypeName = 'long' then
    Exit('clong');
  if TypeName = 'unsigned long' then
    Exit('culong');
  if TypeName = 'long long' then
    Exit('clonglong');
  if TypeName = 'unsigned long long' then
    Exit('culonglong');
  if TypeName = 'float' then
    Exit('cfloat');
  if TypeName = 'double' then
    Exit('cdouble');
  if TypeName = 'size_t' then
    Exit('csize_t');
  Result := TypeName;
end;

function ConvertCTypeToPascal(const ATypeName: string): string;
var
  ArrayLengths: array of Integer;
  ArrayTypeName: string;
  BaseTypeName: string;
  ArrayIndex: Integer;
  PointerDepth: Integer;
  TypeName: string;
begin
  TypeName := NormalizeCType(ATypeName);
  SetLength(ArrayLengths, 0);
  while ParseTrailingArrayLength(TypeName, ArrayIndex) do
  begin
    SetLength(ArrayLengths, Length(ArrayLengths) + 1);
    ArrayLengths[High(ArrayLengths)] := ArrayIndex;
  end;

  PointerDepth := 0;
  while EndsText('*', TypeName) do
  begin
    Inc(PointerDepth);
    TypeName := Trim(Copy(TypeName, 1, Length(TypeName) - 1));
  end;

  BaseTypeName := NormalizeCType(TypeName);
  Result := MapBaseCTypeToPascal(BaseTypeName);

  if PointerDepth > 0 then
  begin
    if SameText(BaseTypeName, 'char') then
      Result := 'PChar'
    else if SameText(BaseTypeName, 'void') or SameText(Result, 'Pointer') then
      Result := 'Pointer'
    else
      Result := 'P' + Result;

    while PointerDepth > 1 do
    begin
      if Result = 'PChar' then
        Result := 'PPChar'
      else if Result = 'Pointer' then
        Result := 'PPointer'
      else
        Result := 'P' + Result;
      Dec(PointerDepth);
    end;
  end;

  for ArrayIndex := High(ArrayLengths) downto Low(ArrayLengths) do
  begin
    ArrayTypeName := Result;
    Result := Format('array[0..%d] of %s', [ArrayLengths[ArrayIndex] - 1, ArrayTypeName]);
  end;
end;

function BuildFieldArray(ARecordNode: TJSONObject): TJSONArray;
var
  Fields: TJSONArray;
  InnerArray: TJSONArray;
  FieldNode: TJSONObject;
  FieldObject: TJSONObject;
  Index: Integer;
begin
  Fields := TJSONArray.Create;
  InnerArray := GetObjectArray(ARecordNode, 'inner');
  if InnerArray <> nil then
    for Index := 0 to InnerArray.Count - 1 do
      if (InnerArray.Items[Index].JSONType = jtObject) then
      begin
        FieldNode := TJSONObject(InnerArray.Items[Index]);
        if GetObjectString(FieldNode, 'kind') <> 'FieldDecl' then
          Continue;
        FieldObject := TJSONObject.Create;
        FieldObject.Add('name', GetObjectString(FieldNode, 'name'));
        FieldObject.Add('type', GetTypeQualType(FieldNode));
        AddSourceLocation(FieldObject, FieldNode);
        Fields.Add(FieldObject);
      end;
  Result := Fields;
end;

function BuildEnumValueArray(AEnumNode: TJSONObject): TJSONArray;
var
  Values: TJSONArray;
  InnerArray: TJSONArray;
  EnumNode: TJSONObject;
  ValueObject: TJSONObject;
  RawValue: string;
  NextValue: Int64;
  Index: Integer;
begin
  Values := TJSONArray.Create;
  InnerArray := GetObjectArray(AEnumNode, 'inner');
  NextValue := 0;
  if InnerArray <> nil then
    for Index := 0 to InnerArray.Count - 1 do
      if InnerArray.Items[Index].JSONType = jtObject then
      begin
        EnumNode := TJSONObject(InnerArray.Items[Index]);
        if GetObjectString(EnumNode, 'kind') <> 'EnumConstantDecl' then
          Continue;

        ValueObject := TJSONObject.Create;
        ValueObject.Add('name', GetObjectString(EnumNode, 'name'));

        RawValue := '';
        if GetObjectArray(EnumNode, 'inner') <> nil then
        begin
          if (GetObjectArray(EnumNode, 'inner').Count > 0) and
            (GetObjectArray(EnumNode, 'inner').Items[0].JSONType = jtObject) then
            RawValue := GetObjectString(TJSONObject(GetObjectArray(EnumNode, 'inner').Items[0]), 'value');
        end;

        if RawValue = '' then
          RawValue := IntToStr(NextValue);
        ValueObject.Add('value', RawValue);
        AddSourceLocation(ValueObject, EnumNode);
        NextValue := StrToInt64Def(RawValue, NextValue) + 1;
        Values.Add(ValueObject);
      end;
  Result := Values;
end;

function FindOwnedRecordId(ATypedefNode: TJSONObject): string;
var
  InnerArray: TJSONArray;
  ChildObject: TJSONObject;
  OwnedTagDecl: TJSONObject;
  Index: Integer;
begin
  Result := '';
  InnerArray := GetObjectArray(ATypedefNode, 'inner');
  if InnerArray = nil then
    Exit;

  for Index := 0 to InnerArray.Count - 1 do
    if InnerArray.Items[Index].JSONType = jtObject then
    begin
      ChildObject := TJSONObject(InnerArray.Items[Index]);
      OwnedTagDecl := GetObjectObject(ChildObject, 'ownedTagDecl');
      Result := GetObjectString(OwnedTagDecl, 'id');
      if Result <> '' then
        Exit;
    end;
end;

function FindOwnedEnumId(ATypedefNode: TJSONObject): string;
var
  InnerArray: TJSONArray;
  ChildObject: TJSONObject;
  OwnedTagDecl: TJSONObject;
  Index: Integer;
begin
  Result := '';
  InnerArray := GetObjectArray(ATypedefNode, 'inner');
  if InnerArray = nil then
    Exit;

  for Index := 0 to InnerArray.Count - 1 do
    if InnerArray.Items[Index].JSONType = jtObject then
    begin
      ChildObject := TJSONObject(InnerArray.Items[Index]);
      OwnedTagDecl := GetObjectObject(ChildObject, 'ownedTagDecl');
      if GetObjectString(OwnedTagDecl, 'kind') <> 'EnumDecl' then
        Continue;
      Result := GetObjectString(OwnedTagDecl, 'id');
      if Result <> '' then
        Exit;
    end;
end;

function BuildParameterArray(AFunctionNode: TJSONObject): TJSONArray;
var
  Parameters: TJSONArray;
  InnerArray: TJSONArray;
  ParamNode: TJSONObject;
  ParamObject: TJSONObject;
  Index: Integer;
begin
  Parameters := TJSONArray.Create;
  InnerArray := GetObjectArray(AFunctionNode, 'inner');
  if InnerArray <> nil then
    for Index := 0 to InnerArray.Count - 1 do
      if InnerArray.Items[Index].JSONType = jtObject then
      begin
        ParamNode := TJSONObject(InnerArray.Items[Index]);
        if GetObjectString(ParamNode, 'kind') <> 'ParmVarDecl' then
          Continue;
        ParamObject := TJSONObject.Create;
        ParamObject.Add('name', GetObjectString(ParamNode, 'name'));
        ParamObject.Add('type', GetTypeQualType(ParamNode));
        AddSourceLocation(ParamObject, ParamNode);
        Parameters.Add(ParamObject);
      end;
  Result := Parameters;
end;

function FindDescendantByKind(ANode: TJSONObject; const AKind: string): TJSONObject;
var
  InnerArray: TJSONArray;
  CandidateNode: TJSONObject;
  Index: Integer;
begin
  Result := nil;
  if ANode = nil then
    Exit;

  if GetObjectString(ANode, 'kind') = AKind then
    Exit(ANode);

  InnerArray := GetObjectArray(ANode, 'inner');
  if InnerArray = nil then
    Exit;

  for Index := 0 to InnerArray.Count - 1 do
    if InnerArray.Items[Index].JSONType = jtObject then
    begin
      CandidateNode := FindDescendantByKind(TJSONObject(InnerArray.Items[Index]), AKind);
      if CandidateNode <> nil then
        Exit(CandidateNode);
    end;
end;

function BuildCallbackInfo(ATypedefNode: TJSONObject): TJSONObject;
var
  FunctionProtoNode: TJSONObject;
  InnerArray: TJSONArray;
  ParamObject: TJSONObject;
  ParamsArray: TJSONArray;
  ParamNode: TJSONObject;
  Index: Integer;
begin
  Result := nil;
  FunctionProtoNode := FindDescendantByKind(ATypedefNode, 'FunctionProtoType');
  if FunctionProtoNode = nil then
    Exit;

  Result := TJSONObject.Create;
  Result.Add('cc', GetObjectString(FunctionProtoNode, 'cc'));
  InnerArray := GetObjectArray(FunctionProtoNode, 'inner');
  if (InnerArray <> nil) and (InnerArray.Count > 0) and
    (InnerArray.Items[0].JSONType = jtObject) then
    Result.Add('resultType', GetTypeQualType(TJSONObject(InnerArray.Items[0])))
  else
    Result.Add('resultType', 'void');

  ParamsArray := TJSONArray.Create;
  if InnerArray <> nil then
    for Index := 1 to InnerArray.Count - 1 do
      if InnerArray.Items[Index].JSONType = jtObject then
      begin
        ParamNode := TJSONObject(InnerArray.Items[Index]);
        ParamObject := TJSONObject.Create;
        ParamObject.Add('type', GetTypeQualType(ParamNode));
        ParamsArray.Add(ParamObject);
      end;
  Result.Add('params', ParamsArray);
end;

function BuildFilteredNode(ANode: TJSONObject): TJSONObject;
var
  KindName: string;
  CallbackInfo: TJSONObject;
begin
  Result := nil;
  KindName := GetObjectString(ANode, 'kind');

  if (KindName = 'RecordDecl') and GetObjectBoolean(ANode, 'completeDefinition') then
  begin
    Result := TJSONObject.Create;
    Result.Add('kind', KindName);
    Result.Add('id', GetObjectString(ANode, 'id'));
    Result.Add('name', GetObjectString(ANode, 'name'));
    AddSourceLocation(Result, ANode);
    Result.Add('fields', BuildFieldArray(ANode));
    Exit;
  end;

  if KindName = 'EnumDecl' then
  begin
    Result := TJSONObject.Create;
    Result.Add('kind', KindName);
    Result.Add('id', GetObjectString(ANode, 'id'));
    Result.Add('name', GetObjectString(ANode, 'name'));
    AddSourceLocation(Result, ANode);
    Result.Add('values', BuildEnumValueArray(ANode));
    Exit;
  end;

  if KindName = 'TypedefDecl' then
  begin
    Result := TJSONObject.Create;
    Result.Add('kind', KindName);
    Result.Add('name', GetObjectString(ANode, 'name'));
    AddSourceLocation(Result, ANode);
    Result.Add('type', GetTypeQualType(ANode));
    Result.Add('recordId', FindOwnedRecordId(ANode));
    Result.Add('enumId', FindOwnedEnumId(ANode));
    CallbackInfo := BuildCallbackInfo(ANode);
    if CallbackInfo <> nil then
      Result.Add('callback', CallbackInfo);
    Exit;
  end;

  if KindName = 'FunctionDecl' then
  begin
    Result := TJSONObject.Create;
    Result.Add('kind', KindName);
    Result.Add('name', GetObjectString(ANode, 'name'));
    AddSourceLocation(Result, ANode);
    Result.Add('resultType', ExtractFunctionResultType(GetTypeQualType(ANode)));
    Result.Add('params', BuildParameterArray(ANode));
    Exit;
  end;
end;

function FindFilteredRecordNode(AFilteredNodes: TJSONArray; const ARecordId: string): TJSONObject;
var
  Node: TJSONObject;
  Index: Integer;
begin
  Result := nil;
  if ARecordId = '' then
    Exit;

  for Index := 0 to AFilteredNodes.Count - 1 do
    if AFilteredNodes.Items[Index].JSONType = jtObject then
    begin
      Node := TJSONObject(AFilteredNodes.Items[Index]);
      if (GetObjectString(Node, 'kind') = 'RecordDecl') and
        (GetObjectString(Node, 'id') = ARecordId) then
        Exit(Node);
    end;
end;

function FindFilteredEnumNode(AFilteredNodes: TJSONArray; const AEnumId: string): TJSONObject;
var
  Node: TJSONObject;
  Index: Integer;
begin
  Result := nil;
  if AEnumId = '' then
    Exit;

  for Index := 0 to AFilteredNodes.Count - 1 do
    if AFilteredNodes.Items[Index].JSONType = jtObject then
    begin
      Node := TJSONObject(AFilteredNodes.Items[Index]);
      if (GetObjectString(Node, 'kind') = 'EnumDecl') and
        (GetObjectString(Node, 'id') = AEnumId) then
        Exit(Node);
    end;
end;

function BuildRecordDefinition(const AHeaderDisplayName, ATypeName: string;
  ADeclarationNode, ARecordNode: TJSONObject): string;
var
  Fields: TJSONArray;
  FieldObject: TJSONObject;
  Lines: TStringList;
  FieldName: string;
  FieldType: string;
  Index: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.Add('  ' + ATypeName + ' = record' +
      BuildSourceComment(AHeaderDisplayName, ADeclarationNode));
    Fields := GetObjectArray(ARecordNode, 'fields');
    if Fields <> nil then
      for Index := 0 to Fields.Count - 1 do
        if Fields.Items[Index].JSONType = jtObject then
        begin
          FieldObject := TJSONObject(Fields.Items[Index]);
          FieldName := EscapePascalIdentifier(GetObjectString(FieldObject, 'name'));
          FieldType := ConvertCTypeToPascal(GetObjectString(FieldObject, 'type'));
          if FieldName <> '' then
            Lines.Add('    ' + FieldName + ': ' + FieldType + ';' +
              BuildSourceComment(AHeaderDisplayName, FieldObject));
        end;
    AlignTrailingComments(Lines);
    Lines.Add('  end;');
    Lines.Add(BuildPointerAliasDefinition(ATypeName));
    Lines.Add(BuildPointerPointerAliasDefinition(ATypeName));
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function BuildEnumDefinition(const AHeaderDisplayName, ATypeName: string;
  ADeclarationNode, AEnumNode: TJSONObject): string;
var
  Values: TJSONArray;
  ValueObject: TJSONObject;
  Lines: TStringList;
  EntryText: string;
  Index: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.Add('  ' + ATypeName + ' = (' +
      BuildSourceComment(AHeaderDisplayName, ADeclarationNode));
    Values := GetObjectArray(AEnumNode, 'values');
    if Values <> nil then
      for Index := 0 to Values.Count - 1 do
        if Values.Items[Index].JSONType = jtObject then
        begin
          ValueObject := TJSONObject(Values.Items[Index]);
          EntryText := '    ' + GetObjectString(ValueObject, 'name') + ' = ' +
            GetObjectString(ValueObject, 'value');
          if Index < Values.Count - 1 then
            EntryText := EntryText + ',';
          EntryText := EntryText + BuildSourceComment(AHeaderDisplayName, ValueObject);
          Lines.Add(EntryText);
        end;
    AlignTrailingComments(Lines);
    Lines.Add('  );');
    Lines.Add(BuildPointerAliasDefinition(ATypeName));
    Lines.Add(BuildPointerPointerAliasDefinition(ATypeName));
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function BuildOpaqueRecordDefinition(const AHeaderDisplayName, ATypeName: string;
  ADeclarationNode: TJSONObject): string;
begin
  Result := '  ' + ATypeName + ' = record end;' +
    BuildSourceComment(AHeaderDisplayName, ADeclarationNode) + LineEnding +
    BuildPointerAliasDefinition(ATypeName) + LineEnding +
    BuildPointerPointerAliasDefinition(ATypeName) + LineEnding;
end;

function ExtractLibraryBaseName(const AHeaderFileName: string): string;
begin
  Result := ChangeFileExt(ExtractFileName(AHeaderFileName), '');
  if Result = '' then
    Result := 'library';
end;

function BuildParameterList(AParameters: TJSONArray): string;
var
  ParamObject: TJSONObject;
  ParamName: string;
  ParamType: string;
  Index: Integer;
begin
  Result := '';
  if AParameters = nil then
    Exit;

  for Index := 0 to AParameters.Count - 1 do
    if AParameters.Items[Index].JSONType = jtObject then
    begin
      ParamObject := TJSONObject(AParameters.Items[Index]);
      ParamName := EscapePascalIdentifier(GetObjectString(ParamObject, 'name'));
      if ParamName = '' then
        ParamName := 'arg' + IntToStr(Index + 1);
      ParamType := ConvertCTypeToPascal(GetObjectString(ParamObject, 'type'));
      if Result <> '' then
        Result := Result + '; ';
      Result := Result + ParamName + ': ' + ParamType;
  end;
end;

function BuildCallbackDefinition(const ATypeName: string; ACallbackInfo: TJSONObject): string;
var
  ResultType: string;
  Signature: string;
  CallingConvention: string;
begin
  Signature := BuildParameterList(GetObjectArray(ACallbackInfo, 'params'));
  ResultType := NormalizeCType(GetObjectString(ACallbackInfo, 'resultType'));
  CallingConvention := GetObjectString(ACallbackInfo, 'cc');
  if CallingConvention = '' then
    CallingConvention := 'cdecl';

  if ResultType = 'void' then
  begin
    if Signature = '' then
      Result := '  ' + ATypeName + ' = procedure; ' + CallingConvention + ';'
    else
      Result := '  ' + ATypeName + ' = procedure(' + Signature + '); ' +
        CallingConvention + ';';
  end
  else
  begin
    if Signature = '' then
      Result := '  ' + ATypeName + ' = function: ' +
        ConvertCTypeToPascal(ResultType) + '; ' + CallingConvention + ';'
    else
      Result := '  ' + ATypeName + ' = function(' + Signature + '): ' +
        ConvertCTypeToPascal(ResultType) + '; ' + CallingConvention + ';';
  end;
end;

function TFPH2PasAST.RunClang: string;
var
  ClangProcess: TFPH2PasClang;
  HeaderPath: string;
begin
  HeaderPath := ExpandFileName(FHeaderFileName);
  if not FileExists(HeaderPath) then
    raise EFPH2PasAST.CreateFmt('Header file not found: %s', [HeaderPath]);

  ClangProcess := TFPH2PasClang.Create(FClangExecutable, [
    '-Xclang', '-ast-dump=json', '-fsyntax-only', '-x', 'c-header', HeaderPath
  ]);
  try
    try
      Result := ClangProcess.Execute;
    except
      on E: EFPH2PasClang do
        raise EFPH2PasAST.CreateFmt(
          'clang AST extraction failed for %s:%s%s',
          [HeaderPath, LineEnding, Trim(E.Message)]
        );
    end;
  finally
    ClangProcess.Free;
  end;
end;

function TFPH2PasAST.FilterAST(const ARawASTText: string): string;
var
  RootNode: TJSONObject;
  InnerArray: TJSONArray;
  FilteredNodes: TJSONArray;
  Node: TJSONObject;
  FilteredNode: TJSONObject;
  JSONData: TJSONData;
  HeaderPath: string;
  Index: Integer;
begin
  HeaderPath := ExpandFileName(FHeaderFileName);
  JSONData := GetJSON(ARawASTText);
  try
    if JSONData.JSONType <> jtObject then
      raise EFPH2PasAST.Create('Unexpected AST root node.');

    RootNode := TJSONObject(JSONData);
    InnerArray := GetObjectArray(RootNode, 'inner');
    FilteredNodes := TJSONArray.Create;
    try
      if InnerArray <> nil then
        for Index := 0 to InnerArray.Count - 1 do
          if InnerArray.Items[Index].JSONType = jtObject then
          begin
            Node := TJSONObject(InnerArray.Items[Index]);
            if not NodeBelongsToHeader(Node, HeaderPath) then
              Continue;
            FilteredNode := BuildFilteredNode(Node);
            if FilteredNode <> nil then
              FilteredNodes.Add(FilteredNode);
          end;
      Result := FilteredNodes.FormatJSON;
    finally
      FilteredNodes.Free;
    end;
  finally
    JSONData.Free;
  end;
end;

function TFPH2PasAST.ConvertASTToPascal(const AFilteredASTText: string): string;
var
  FilteredNodes: TJSONArray;
  JSONData: TJSONData;
  TypeLines: TStringList;
  RoutineLines: TStringList;
  EmittedTypes: TStringList;
  Node: TJSONObject;
  RecordNode: TJSONObject;
  EnumNode: TJSONObject;
  CallbackInfo: TJSONObject;
  Parameters: TJSONArray;
  HeaderDisplayName: string;
  LibraryBaseName: string;
  RoutineName: string;
  ExternalName: string;
  KindName: string;
  TypeName: string;
  PascalType: string;
  Signature: string;
  Index: Integer;
begin
  JSONData := GetJSON(AFilteredASTText);
  try
    if JSONData.JSONType <> jtArray then
      raise EFPH2PasAST.Create('Unexpected filtered AST root node.');

    FilteredNodes := TJSONArray(JSONData);
    TypeLines := TStringList.Create;
    RoutineLines := TStringList.Create;
    EmittedTypes := TStringList.Create;
    try
      HeaderDisplayName := ExtractFileName(FHeaderFileName);
      if FLibraryName <> '' then
        LibraryBaseName := FLibraryName
      else
        LibraryBaseName := ExtractLibraryBaseName(FHeaderFileName);
      EmittedTypes.Sorted := True;
      EmittedTypes.Duplicates := dupIgnore;

      for Index := 0 to FilteredNodes.Count - 1 do
        if FilteredNodes.Items[Index].JSONType = jtObject then
        begin
          Node := TJSONObject(FilteredNodes.Items[Index]);
          KindName := GetObjectString(Node, 'kind');

          if KindName = 'EnumDecl' then
          begin
            TypeName := GetObjectString(Node, 'name');
            if (TypeName = '') or (EmittedTypes.IndexOf(TypeName) >= 0) then
              Continue;
            TypeLines.Text := TypeLines.Text +
              BuildEnumDefinition(HeaderDisplayName, TypeName, Node, Node);
            EmittedTypes.Add(TypeName);
            Continue;
          end;

          if KindName = 'TypedefDecl' then
          begin
            TypeName := GetObjectString(Node, 'name');
            if (TypeName = '') or (EmittedTypes.IndexOf(TypeName) >= 0) then
              Continue;

            RecordNode := FindFilteredRecordNode(FilteredNodes, GetObjectString(Node, 'recordId'));
            if RecordNode <> nil then
              TypeLines.Text := TypeLines.Text +
                BuildRecordDefinition(HeaderDisplayName, TypeName, Node, RecordNode)
            else
            begin
              EnumNode := FindFilteredEnumNode(FilteredNodes, GetObjectString(Node, 'enumId'));
              if EnumNode <> nil then
                TypeLines.Text := TypeLines.Text +
                  BuildEnumDefinition(HeaderDisplayName, TypeName, Node, EnumNode)
              else
              begin
                CallbackInfo := GetObjectObject(Node, 'callback');
                if CallbackInfo <> nil then
                begin
                  TypeLines.Add(BuildCallbackDefinition(TypeName, CallbackInfo) +
                    BuildSourceComment(HeaderDisplayName, Node));
                  TypeLines.Add(BuildPointerAliasDefinition(TypeName));
                  TypeLines.Add(BuildPointerPointerAliasDefinition(TypeName));
                end
                else
                begin
                  PascalType := ConvertCTypeToPascal(GetObjectString(Node, 'type'));
                  if (PascalType <> '') and (PascalType <> TypeName) then
                  begin
                    TypeLines.Add('  ' + TypeName + ' = ' + PascalType + ';' +
                      BuildSourceComment(HeaderDisplayName, Node));
                    TypeLines.Add(BuildPointerAliasDefinition(TypeName));
                    TypeLines.Add(BuildPointerPointerAliasDefinition(TypeName));
                  end
                  else if GetObjectString(Node, 'recordId') <> '' then
                    TypeLines.Text := TypeLines.Text +
                      BuildOpaqueRecordDefinition(HeaderDisplayName, TypeName, Node);
                end;
              end;
            end;
            EmittedTypes.Add(TypeName);
            Continue;
          end;

          if KindName = 'RecordDecl' then
          begin
            TypeName := GetObjectString(Node, 'name');
            if (TypeName = '') or (EmittedTypes.IndexOf(TypeName) >= 0) then
              Continue;
            TypeLines.Text := TypeLines.Text +
              BuildRecordDefinition(HeaderDisplayName, TypeName, Node, Node);
            EmittedTypes.Add(TypeName);
            Continue;
          end;

          if KindName = 'FunctionDecl' then
          begin
            Signature := BuildParameterList(GetObjectArray(Node, 'params'));
            Parameters := GetObjectArray(Node, 'params');
            ExternalName := GetObjectString(Node, 'name');
            RoutineName := EscapePascalIdentifier(ExternalName);
            PascalType := ConvertCTypeToPascal(GetObjectString(Node, 'resultType'));
            if NormalizeCType(GetObjectString(Node, 'resultType')) = 'void' then
            begin
              if Parameters = nil then
                RoutineLines.Add('procedure ' + RoutineName +
                  '; cdecl; external ''' + LibraryBaseName + ''' name ''' + ExternalName + ''';' +
                  BuildSourceComment(HeaderDisplayName, Node))
              else
                RoutineLines.Add('procedure ' + RoutineName +
                  '(' + Signature + '); cdecl; external ''' + LibraryBaseName + ''' name ''' +
                  ExternalName + ''';' +
                  BuildSourceComment(HeaderDisplayName, Node));
            end
            else
            begin
              if Signature = '' then
                RoutineLines.Add('function ' + RoutineName + ': ' +
                  PascalType + '; cdecl; external ''' + LibraryBaseName + ''' name ''' +
                  ExternalName + ''';' +
                  BuildSourceComment(HeaderDisplayName, Node))
              else
                RoutineLines.Add('function ' + RoutineName +
                  '(' + Signature + '): ' + PascalType + '; cdecl; external ''' +
                  LibraryBaseName + ''' name ''' + ExternalName + ''';' +
                  BuildSourceComment(HeaderDisplayName, Node));
            end;
          end;
        end;

      Result := '// AST translation generated from ' + ExtractFileName(FHeaderFileName) + LineEnding;
      if TypeLines.Count > 0 then
      begin
        Result := Result + 'type' + LineEnding + TypeLines.Text;
        if not EndsText(LineEnding + LineEnding, Result) then
          Result := Result + LineEnding;
      end;
      if RoutineLines.Count > 0 then
      begin
        if not EndsText(LineEnding, Result) then
          Result := Result + LineEnding;
        Result := Result + RoutineLines.Text;
      end;
      Result := TrimRight(Result);
    finally
      EmittedTypes.Free;
      RoutineLines.Free;
      TypeLines.Free;
    end;
  finally
    JSONData.Free;
  end;
end;

function TFPH2PasAST.Execute: string;
var
  FilteredASTText: string;
begin
  FilteredASTText := FilterAST(RunClang);
  Result := ConvertASTToPascal(FilteredASTText);
end;

end.
