/************************************************************************
 * ora2pg_set_sequence.sql - set sequences                              *
 *                                                                      *
 * @project    Technical report for Oracle to PostgreSQL Migration      *
 * @build_no   12                                                       *
 * @build_date $(BUILD_DATE)                                            *
 * @file       $(MAIN_SCRIPT_NAME)                                      *
 * @author     Igor Melnikov                                            *
 * @version    1.0.0                                                    *
 * @history                                                             *
 *   Igor Melnikov 05.12.2025 - created                                 *
 *   Igor Melnikov 15.03.2026 - support for ALL - all not built-in      *
 *                               oracle schemas                         *
 ************************************************************************
 * Copyright: FelixDB Software                                          *
 * email: i.melnikov71@gmail.com                                        *
 ***********************************************************************/

set echo off
set define on
set verify off
set feedback off
set trim off
set trimspool off
set serveroutput on size unlimited format wrapped
set tab off
set term on
set sqlblanklines on 
set truncate off
set line 120
set heading off
set pagesize 0

spool oracle2pg_seq.log

--clear screen


define MAIN_SCRIPT_NAME=oracle2pg_seq.sql

var v_gVersion varchar2(32)
exec :v_gVersion := '1.0.0.0.0';

var v_xErrorFlag number
exec :v_xErrorFlag := 0;

var v_xNext char(1)
exec :v_xNext := 'Y';

var v_gOutput clob


column rep_file new_value REPORT_FILE

var v_gReport_file  varchar2(100)
exec :v_gReport_file := 'pg_sequence.sql';





declare
  function getNowStr return varchar2 is
  begin
    return to_char(sysdate,'dd.mm.yyyy hh24:mi:ss');
  end;
begin
  dbms_output.put_line('=================================================================================================');
  dbms_output.put_line('Oracle to PostgreSQL Sequence syncronizer: Release ' || :v_gVersion || ' - Production on ' || getNowStr());
  dbms_output.new_line;
  dbms_output.put_line('&MAIN_SCRIPT_NAME - Sequence syncronizer for Oracle to PostgreSQL migration');
  dbms_output.new_line;
  dbms_output.put_line('Copyright (c) 2025,2026 Igor Melnikov.  All rights reserved.');
  dbms_output.new_line;
  dbms_output.new_line;
end;
/


declare

  cStringMaxLength constant simple_integer := 32767;

  subtype 
    String is varchar2(32767 char);

  type
    THashArrayOfString is table of String index by String;

  type
    TArrayOfString is table of String index by pls_integer;

  type
    TSetOfString is table of varchar2(1024);

  type
    TParameterInfo is record
    (
      Name           varchar2(32),      
      Description    varchar2(128),
      PossibleValues varchar2(128),
      Required       boolean,
      DefaultValue   varchar2(128),
      Visible        boolean,
      AndFlag        boolean
    );

  type
    TParameterInfoArray is table of TParameterInfo index by pls_integer;

  v_gParametersDefinition TParameterInfoArray;

  type
    TConfig is record
    (
      Schemas            TArrayOfString,
      ExcludeSchemas     TArrayOfString,
      ReportFileName     String,
      IsTrace            boolean
    );



  gDebugFlag               constant boolean := true;           

  v_gConfig                TConfig;

  ECommandLineEmpty            exception;
  EParameterNameNotDefined     exception;
  ECommandLineHelp             exception;
  EAbort                       exception;
  ENotCorrectTablespaces       exception;
  EDatafileNotFoundInBackupset exception;

  v_xParameterValues       THashArrayOfString;
  v_gErrorText             String;
  v_gDebug                 boolean := false;

  procedure print(v_pStr in String) is
  begin
    dbms_output.put_line(v_pStr);
  end;

  procedure leave(v_pModuleName in varchar2) is
  begin
    if v_gDebug then
      print('Exit from module ' || v_pModuleName);
    end if;
  end;


  procedure enter(v_pModuleName in varchar2) is
  begin
    if v_gDebug then
      print('Enter to module ' || v_pModuleName);
    end if;
  end;


  procedure trace(v_pLine in String) is
  begin 
    if v_gDebug then
      print('Trace: ' || v_pLine);
    end if;
  end;


  procedure print(v_pArray in THashArrayOfString) is
    v_xCurrentIndex varchar2(32);
  begin
    if v_pArray.count = 0 then
      return;
    end if;

    v_xCurrentIndex := v_pArray.first;

    loop
      print(v_xCurrentIndex || ' => ' || v_pArray(v_xCurrentIndex));

      exit when v_xCurrentIndex = v_pArray.last;

      v_xCurrentIndex := v_pArray.next(v_xCurrentIndex);
    end loop;
  end;


  function getNowStr return varchar2 is
  begin
    return to_char(sysdate,'dd.mm.yyyy hh24:mi:ss');
  end;

  function getSplitStrings(v_pLine      in String,
                           v_pDelimiter in varchar2) return TArrayOfString is
    v_xResult   TArrayOfString;
    v_xCurrPos  pls_integer    := 1;
    v_xToken    String;
    v_xCurrChar char(1);
    v_xCount    pls_integer;
  begin
    if v_pLine is null then
      return v_xResult;
    end if;

    while v_xCurrPos <= length(v_pLine)
    loop
      v_xCurrChar := substr(v_pLine,v_xCurrPos,1);

      if v_xCurrChar = v_pDelimiter then
        v_xResult(v_xResult.Count+1) := v_xToken;
        v_xToken := '';
      else
        v_xToken := v_xToken || v_xCurrChar;
      end if;

      v_xCurrPos := v_xCurrPos + 1;
    end loop;

    if v_xToken is not null then
      v_xResult(v_xResult.Count+1) := v_xToken;
    end if;

    return v_xResult;
  end;

  function getArrayToComma(v_pArray in TArrayOfString) return String is
    v_xRes String;
  begin
    enter('getArrayToComma ...');

    for v_xIndex in 1..v_pArray.count
    loop
      v_xRes := v_xRes || ',' || v_pArray(v_xIndex);
      trace('length => ' || length(v_xRes));
    end loop;

    trace('getArrayToComma.Step1');

    if nvl(length(v_xRes),0) > 0 then
      trace('getArrayToComma.Step1.1');
      return substr(v_xRes,2);
    end if;

    trace('getArrayToComma.Step2');

    leave('getArrayToComma ...');

    trace('getArrayToComma.Step3');

    return v_xRes;
  end; 

  
  function getVarchar2s(v_pArray in TArrayOfString) return dbms_sql.varchar2s is
    v_xRes dbms_sql.varchar2s;
  begin
    if v_pArray is null or v_pArray.count = 0 then
      return v_xRes;
    end if; 

    for v_xIndex in 1..v_pArray.count
    loop
      v_xRes(v_xIndex) := v_pArray(v_xIndex);
    end loop;

    return v_xRes;
  end; 



  procedure print(v_pArray     in TArrayOfString,
                  v_pShowIndex in boolean := true) is
    v_xLine String;
  begin
    print('-------------------------------------------------------------------------------');
    if v_pArray is null or v_pArray.count = 0 then
      print('String Array is empry!!!');
      print('-------------------------------------------------------------------------------');
      return;
    end if;

    for v_xIndex in 1..v_pArray.count
    loop
      if v_pShowIndex then
        v_xLine := to_char(v_xIndex) || ' => ';
      end if;

      print(v_xLine || v_pArray(v_xIndex));
    end loop;

    print('-------------------------------------------------------------------------------');
  end;


  procedure print(v_pConfig in TConfig) is
  begin
    if not v_gDebug then
      return;
    end if;

    print('--------------          Passed parameters:       -------------------');
    print('--------------------------------------------------------------------');

  end;


  function getMinusStrings(v_pFirstArray  in out nocopy TArrayOfString,
                           v_pSecondArray in out nocopy TArrayOfString) return TArrayOfString is
    v_xRes       TArrayOfString;
    v_xFoundFlag boolean;
  begin
    for v_xFirstIndex in 1..v_pFirstArray.count
    loop
      v_xFoundFlag := false;

      for v_xSecondIndex in 1..v_pSecondArray.count 
      loop
        if v_pFirstArray(v_xFirstIndex) = v_pSecondArray(v_xSecondIndex) then
          v_xFoundFlag := true;
          exit;
        end if;
      end loop;

      if not v_xFoundFlag then
        v_xRes(v_xRes.count+1) := v_pFirstArray(v_xFirstIndex);
      end if;
    end loop;

    return v_xRes;
  end;
  
  function getUserDefinedSchemas return TArrayOfString is
    v_xRes TArrayOfString;
  begin
    for fUser in (select
                    username
                  from
                    dba_users
                  where
                    username not in ('WMSYS','SYS','SYSTEM','AUDSYS','MDSYS','CTXSYS','XDB','WKSYS','LBACSYS','OLAPSYS','DMSYS','ODM','ORDSYS','ORDDATA', 
                                     'ORDPLUGINS','SI_INFORMTN_SCHEMA','OUTLN','DBSNMP','MGMT_VIEW','OWBSYS','XS$NULL',  'SPATIAL_WFS_ADMIN_USR',
                                     'TSMSYS','WKPROXY','ORACLE_OCM','SPATIAL_CSW_ADMIN_USR','SYSMAN','DIP','EXFSYS','ANONYMOUS','MDDATA','WK_TEST','APPQOSSYS',
                                     'FLOWS_FILES','APEX_040200','APEX_PUBLIC_USER','OJVMSYS','GSMADMIN_INTERNAL','APEX_180200',
                                     'SYS$UMF',  'DBSFWUSER', 'GGSYS', 'GSMCATUSER', 'REMOTE_SCHEDULER_AGENT', 'SYSBACKUP','GSMUSER','SYSRAC','SYSKM','APEX_INSTANCE_ADMIN_USER','SYSDG'))
    loop
      v_xRes(v_xRes.count + 1) := fUser.username;
    end loop;

    return v_xRes;
  end;

  procedure initParametersDefinition is
    procedure addParameter(v_pName           in varchar2,
                           v_pDescription    in varchar2,
                           v_pPossibleValues in varchar2,
                           v_pRequired       in boolean,
                           v_pDefaultValue   in varchar2,
                           v_pVisible        in boolean,
                           v_pAndFlag        in boolean) is
      v_xParameterInfo TParameterInfo;
    begin
      v_xParameterInfo.Name           := v_pName;          
      v_xParameterInfo.Description    := v_pDescription;    
      v_xParameterInfo.PossibleValues := v_pPossibleValues;
      v_xParameterInfo.Required       := v_pRequired;      
      v_xParameterInfo.DefaultValue   := v_pDefaultValue;  
      v_xParameterInfo.Visible        := v_pVisible;       
      v_xParameterInfo.AndFlag        := v_pAndFlag;

      v_gParametersDefinition(v_gParametersDefinition.count+1) := v_xParameterInfo;
    end;

  begin
    addParameter('SCHEMAS','Schemas for migration to PostgreSQL, ALL - all user-defined schemas','',false,'ALL',true,true);
    addParameter('EXCLUDE_SCHEMAS','Schemas excluded from migration','',false,'',true,true);
    addParameter('SQL_FILE','sql script file name for PG ','',false,'pg_sequence.sql',true,true);
    addParameter('HELP','print this message','Y,N',false,'N',true,false);
    addParameter('DEBUG','Debug mode','Y,N',false,'N',true,false);
  end;


  procedure printHelp is
    v_xParameterNameLengthMax pls_integer := 0;
    v_xLine                   varchar2(512);
  begin
    print('You can control how &MAIN_SCRIPT_NAME runs by entering the "gen_restore" command followed');
    print('by various arguments. To specify parameters, you use keywords:');
    dbms_output.new_line;
    print('     Format:  @&MAIN_SCRIPT_NAME parameter1=value1 parameter2=value2');
    dbms_output.new_line;
    print('     Example: @&MAIN_SCRIPT_NAME SCHEMAS=users,users_ind SQL_FILE=report.html');
    print('              @&MAIN_SCRIPT_NAME EXCLUDE_SCHEMAS=SCOTT SQL_FILE=report.html');
    dbms_output.new_line;
    print('Keyword          Description (Default)');
    print('--------------------------------------------------------');

    for v_xIndex in 1..v_gParametersDefinition.count
    loop
      if v_xParameterNameLengthMax < length(v_gParametersDefinition(v_xIndex).Name) then
        v_xParameterNameLengthMax := length(v_gParametersDefinition(v_xIndex).Name);
      end if;
    end loop;

    for v_xIndex in 1..v_gParametersDefinition.count
    loop
      if not v_gParametersDefinition(v_xIndex).visible then
        goto next_iteration;
      end if;

      v_xLine := rpad(v_gParametersDefinition(v_xIndex).Name,v_xParameterNameLengthMax,' ') || '  ' || 
                 v_gParametersDefinition(v_xIndex).Description;

      if v_gParametersDefinition(v_xIndex).PossibleValues is not null then
        v_xLine := v_xLine || ': ';

        if not v_gParametersDefinition(v_xIndex).AndFlag then
          v_xLine := v_xLine || replace(v_gParametersDefinition(v_xIndex).PossibleValues,',','/');
        else
          v_xLine := v_xLine || v_gParametersDefinition(v_xIndex).PossibleValues;
        end if;
      end if;

      if v_gParametersDefinition(v_xIndex).DefaultValue is not null then
        v_xLine := v_xLine || ' (' || v_gParametersDefinition(v_xIndex).DefaultValue || ')';
      end if;

      print(v_xLine);

    <<next_iteration>>
      null;
    end loop;
  end;


  function getParameterValue(v_pParameterName in String) return String is
    function getParameterDefaultValue(v_pParameterName in String) return String is
    begin
      for v_xIndex in 1..v_gParametersDefinition.count
      loop
        if v_gParametersDefinition(v_xIndex).Name = upper(v_pParameterName) then
          return v_gParametersDefinition(v_xIndex).DefaultValue;
        end if;
      end loop;
    end;
  begin
    if not v_xParameterValues.exists(upper(v_pParameterName)) then
      return getParameterDefaultValue(v_pParameterName);
    end if;
      
    return v_xParameterValues(upper(v_pParameterName));
    
  end;


  procedure parseCommandLine is
    v_xCommandLine     varchar2(4000);
    v_xParameterItems  TArrayOfString;
    v_xPos             pls_integer;
    v_xCurrentItem     varchar2(4000);

    /*
      Pack command line - delete blank symbols
    */
    procedure packCommandLine is
      v_xCount           pls_integer;
      v_xIndex           pls_integer := 0;
      v_xTmpCommandLine  varchar2(4000);
      v_xCurrentChar     char(1);
    begin
      v_xCommandLine := trim('&1')  || ' ' || trim('&2')  || ' ' || 
                        trim('&3')  || ' ' || trim('&4')  || ' ' || 
                        trim('&5')  || ' ' || trim('&6')  || ' ' || 
                        trim('&7')  || ' ' || trim('&8')  || ' ' || 
                        trim('&9')  || ' ' || trim('&10');

  
      v_xCommandLine := trim(v_xCommandLine);
  
      v_xCount := nvl(length(v_xCommandLine),0);
  
      if v_xCount = 0 then 
        return;
      end if;
    end;

    function isHelp return boolean is
    begin
      if v_xParameterValues.exists('HELP') then
        if upper(v_xParameterValues('HELP')) = 'Y' then
          return true;
        end if;
      end if;

      return false;
    end;


    procedure checkCommandLine is
      v_xCurrentValues  TArrayOfString;
      v_xPossibleValues TArrayOfString;
      v_xParameterName  varchar2(32);
      v_xFoundFlag      boolean;

      -------  check parameter name correctivity ------
      procedure checkParameterName is
      begin
        v_xParameterName := v_xParameterValues.first;
        for v_xIndex in 1..v_xParameterValues.count
        loop
          v_xFoundFlag := false;
          for v_xIndexDefinition in 1..v_gParametersDefinition.count
          loop 
            if v_xParameterName = v_gParametersDefinition(v_xIndexDefinition).name then
              v_xFoundFlag := true;
              exit;
            end if;
          end loop;
     
          if not v_xFoundFlag then
            print('ERROR: unknown parameter ' || v_xParameterName);
            raise EAbort;
          end if;
     
          v_xParameterName := v_xParameterValues.next(v_xParameterName);
        end loop;
      end;

      -------  check required parameters ------
      procedure checkRequiredParameters is
      begin
        for v_xIndex in 1..v_gParametersDefinition.count
        loop
          if v_gParametersDefinition(v_xIndex).Required then
            if not v_xParameterValues.exists(v_gParametersDefinition(v_xIndex).Name) then
              print('ERROR: not defined value for parameter ' || v_gParametersDefinition(v_xIndex).Name);
              :v_xErrorFlag := 5;
              raise EAbort;
            end if;
          end if;
        end loop;
      end;

      -------  check possible values for parameters ------
      procedure checkPossibleValues is
      begin
        enter('checkPossibleValues');
        for v_xIndex in 1..v_gParametersDefinition.count
        loop
          if v_gParametersDefinition(v_xIndex).PossibleValues is not null then
            if v_xParameterValues.exists(v_gParametersDefinition(v_xIndex).Name) then
  
              if not v_gParametersDefinition(v_xIndex).AndFlag then
                if instr(v_xParameterValues(v_gParametersDefinition(v_xIndex).Name),',') > 0 then
                  print('ERROR: for parameter ' || v_gParametersDefinition(v_xIndex).Name ||
                                       ' possible only one values from ' || v_gParametersDefinition(v_xIndex).PossibleValues);
                  :v_xErrorFlag := 5;
                  raise EAbort;
                end if;
              end if;
  
              v_xCurrentValues  := getSplitStrings(upper(v_xParameterValues(v_gParametersDefinition(v_xIndex).Name)),',');
              v_xPossibleValues := getSplitStrings(v_gParametersDefinition(v_xIndex).PossibleValues,',');

              trace('v_xCurrentValues.count => ' || v_xCurrentValues.count);
  
              for v_xCurrentIndex in 1..v_xCurrentValues.count
              loop
                v_xFoundFlag := false;
                for v_xPossibleIndex in 1..v_xPossibleValues.count
                loop
                  if trim(v_xCurrentValues(v_xCurrentIndex)) = v_xPossibleValues(v_xPossibleIndex) then
                    v_xFoundFlag := true;
                    exit;
                  end if;
                end loop;
  
                if not v_xFoundFlag then
                  print('ERROR: not possible value "' || v_xCurrentValues(v_xCurrentIndex) || 
                                       '" for parameter ' || v_gParametersDefinition(v_xIndex).Name       ||
                                       ' must be one of: ' || v_gParametersDefinition(v_xIndex).PossibleValues);
                  raise EAbort;
                end if;
              end loop;
  
            end if;
          end if;
        end loop;

        leave('checkPossibleValues');
      end;


      procedure readConfig is
      begin
        if upper(getParameterValue('DEBUG')) = 'Y' then
          v_gDebug := true;
          print('Set debug to true');
        end if;

        if upper(getParameterValue('SCHEMAS')) = 'ALL' then
          trace('call getUserDefinedTablespaces');
          v_gConfig.Schemas := getUserDefinedSchemas();
        else
          v_gConfig.Schemas := getSplitStrings(upper(v_xParameterValues('SCHEMAS')),',');
        end if;

        if nvl(length(trim(getParameterValue('EXCLUDE_SCHEMAS'))),0) > 0  then

          if getParameterValue('SCHEMAS') != 'ALL' then
            print('ERROR: XXparameters SCHEMAS and EXCLUDE_SCHEMAS cannot use together');
            :v_xErrorFlag := 5;
            raise EAbort;
          end if;

          v_gConfig.ExcludeSchemas := getSplitStrings(upper(v_xParameterValues('EXCLUDE_SCHEMAS')),',');
          --v_gConfig.Schemas        := getMinusStrings(v_gConfig.Schemas, v_gConfig.ExcludeSchemas);
        end if;

        v_gConfig.ReportFileName            := getParameterValue('SQL_FILE');
        :v_gReport_file := getParameterValue('SQL_FILE');
      end;

    begin
      checkParameterName;
      checkPossibleValues;
      checkRequiredParameters;

      readConfig;
    
    end;

  begin /*  p a r s e C o m m a n d L i n e  */
    packCommandLine;

    if trim(v_xCommandLine) is null then
      --check if have required parameters:
      for v_xIndex in 1..v_gParametersDefinition.count
      loop
        if v_gParametersDefinition(v_xIndex).Required then
          raise ECommandLineEmpty;
        end if;
      end loop;
    end if;

    v_xParameterItems := getSplitStrings(v_xCommandLine,' ');
    for v_xIndex in 1..v_xParameterItems.count
    loop
      v_xCurrentItem := trim(v_xParameterItems(v_xIndex));
      v_xPos := instr(v_xCurrentItem,'=');

      if v_xPos > 0 then
        if trim(substr(v_xCurrentItem,1,v_xPos-1)) is null then
          raise EParameterNameNotDefined;
        end if;

        v_xParameterValues(upper(trim(substr(v_xCurrentItem,1,v_xPos-1)))) := trim(substr(v_xCurrentItem,v_xPos+1));
      else
        v_xParameterValues(upper(v_xCurrentItem)) := '';
      end if; 
    end loop;

    if isHelp then 
      raise ECommandLineHelp;
    end if;

    checkCommandLine;
  end;

  procedure checkParameterValuesCorrect is
    v_xStr   String;
    v_xArray TArrayofString;
  begin
    null;
  end;

  ----------------------------------------------------------
  procedure addPrint(v_pLine in String) is
  ----------------------------------------------------------
  begin
    dbms_lob.writeappend( :v_gOutput, length(v_pLine|| chr(13) || chr(10)), v_pLine || chr(13) || chr(10) );
  end;

  ------------------------------------------------------------------
  -- escape helper
  ------------------------------------------------------------------
  function v_xEscape(p_str in varchar2) return varchar2 is
  begin
    return replace(p_str, '''', '''''');
  end;


procedure generate_pg_sequence_script is
  type t_varchar_table is table of varchar2(4000) index by pls_integer;

  v_xOwners        t_varchar_table; -- parsed owners, e.g. AP,HR,...
  v_xOwners_count  pls_integer := 0;

  v_xOwnerListSQL  varchar2(4000);  -- filled by v_xBuildOwnerList
  v_xOwnerListPG   varchar2(4000);  -- filled by v_xBuildOwnerList

  v_xLine          varchar2(4000);
  v_xTmp           varchar2(4000);

  rc         SYS_REFCURSOR;
  v_owner    VARCHAR2(128);
  v_seq      VARCHAR2(128);

  v_last     NUMBER;
  v_min      NUMBER;
  v_max      NUMBER;
  v_inc      NUMBER;
  v_cycle    VARCHAR2(3);
  v_cache    NUMBER;

  v_pg_schema VARCHAR2(128);


  ------------------------------------------------------------------
  -- Build final schema list (SCHEMAS or EXCLUDE_SCHEMAS)
  ------------------------------------------------------------------
  procedure v_xBuildOwnerList is
    v_excl_upper varchar2(4000);
    v_item varchar2(128);
  begin
    v_xOwnerListSQL := null;
    v_xOwnerListPG  := null;

    -- Mutual exclusion
    if v_gConfig.Schemas.count > 0
       and v_gConfig.ExcludeSchemas.count > 0 then
      raise_application_error(-20050,'SCHEMAS and EXCLUDE_SCHEMAS cannot both be set');
    end if;

    -- SCHEMAS provided
    if v_gConfig.Schemas.count > 0 then
      for i in 1..v_gConfig.Schemas.count loop
        v_item := upper(trim(v_gConfig.Schemas(i)));
        if v_item is not null then
          v_xOwnerListSQL := nvl(v_xOwnerListSQL,'')||''''||v_item||''',';
          v_xOwnerListPG  := nvl(v_xOwnerListPG,'') ||''''||lower(v_item)||''',';
        end if;
      end loop;

    else
      -- EXCLUDE_SCHEMAS mode
      for i in 1..v_gConfig.ExcludeSchemas.count loop
        v_excl_upper := nvl(v_excl_upper,'')||upper(trim(v_gConfig.ExcludeSchemas(i)))||',';
      end loop;

      if v_excl_upper is not null and substr(v_excl_upper,-1)=',' then
        v_excl_upper := substr(v_excl_upper,1,length(v_excl_upper)-1);
      end if;

      for r in (select username from dba_users
                    where account_status='OPEN'
                ) loop
        v_item := upper(r.username);

        if v_excl_upper is not null and instr(','||v_excl_upper||',',','||v_item||',')>0 then
          null;
        else
          v_xOwnerListSQL := nvl(v_xOwnerListSQL,'')||''''||v_item||''',';
          v_xOwnerListPG  := nvl(v_xOwnerListPG,'') ||''''||lower(v_item)||''',';
        end if;
      end loop;
    end if;

    if v_xOwnerListSQL is not null and substr(v_xOwnerListSQL,-1)=',' then
      v_xOwnerListSQL := substr(v_xOwnerListSQL,1,length(v_xOwnerListSQL)-1);
    end if;              

    if v_xOwnerListPG is not null and substr(v_xOwnerListPG,-1)=',' then
      v_xOwnerListPG := substr(v_xOwnerListPG,1,length(v_xOwnerListPG)-1);
    end if;

    -- print(v_xOwnerListPG);
    -- raise_application_error(-20050,'END RAISE');
    
  end v_xBuildOwnerList;



  -- trim single quotes and spaces and split comma-separated owner list like: 'AP','HR'
  procedure v_xParseOwnerList(p_list in varchar2) is
    v_s varchar2(4000) := p_list;
    v_pos pls_integer;
    v_token varchar2(4000);
  begin
    v_xOwners_count := 0;
    if v_s is null then
      return;
    end if;

    -- remove leading/trailing spaces
    v_s := trim(v_s);

    loop
      -- remove leading commas/spaces
      while length(v_s) > 0 and (substr(v_s,1,1)=',' or substr(v_s,1,1)=' ') loop
        v_s := substr(v_s,2);
      end loop;

      exit when v_s is null;

      v_pos := instr(v_s,',');

      if v_pos = 0 then
        v_token := v_s;
        v_s := null;
      else
        v_token := substr(v_s,1,v_pos-1);
        v_s := substr(v_s,v_pos+1);
      end if;

      -- strip quotes and spaces
      v_token := trim(v_token);
      if substr(v_token,1,1) = '''' and substr(v_token,-1,1) = '''' then
        v_token := substr(v_token,2,length(v_token)-2);
      elsif substr(v_token,1,1) = '"' and substr(v_token,-1,1) = '"' then
        v_token := substr(v_token,2,length(v_token)-2);
      end if;

      if v_token is not null then
        if  upper(trim(v_token)) not in ('WMSYS','SYS','SYSTEM','AUDSYS','MDSYS','CTXSYS','XDB','WKSYS','LBACSYS','OLAPSYS','DMSYS','ODM','ORDSYS','ORDDATA', 
                                     'ORDPLUGINS','SI_INFORMTN_SCHEMA','OUTLN','DBSNMP','SCOTT','MGMT_VIEW','OWBSYS','XS$NULL',  'SPATIAL_WFS_ADMIN_USR',
                                     'TSMSYS','WKPROXY','ORACLE_OCM','SPATIAL_CSW_ADMIN_USR','SYSMAN','DIP','EXFSYS','ANONYMOUS','MDDATA','WK_TEST','APPQOSSYS') then
           v_xOwners_count := v_xOwners_count + 1;
           v_xOwners(v_xOwners_count) := upper(trim(v_token));
        end if;
      end if;
    end loop;
  end v_xParseOwnerList;

  -- safe lowercasing for output PG schema
  function v_xPgSchema(p_owner in varchar2) return varchar2 is
  begin
    if p_owner is null then
      return null;
    else
      return lower(p_owner);
    end if;
  end v_xPgSchema;

  -- helper: escape single quote for SQL generation
  function v_xEsc(p in varchar2) return varchar2 is
  begin
    if p is null then return null; end if;
    return replace(p, '''', '''''');
  end v_xEsc;

  ------------------------------------------------------------------
  -- MAIN
  ------------------------------------------------------------------
begin

  enter('generate_pg_sequence_script');

  ------------------------------------------------------------------
  -- Build owner list using existing routine (it fills v_xOwnerListSQL, v_xOwnerListPG)
  ------------------------------------------------------------------
  v_xBuildOwnerList;

  -- make sure we have owner list in SQL-string form
  v_xOwnerListSQL := nvl(v_xOwnerListSQL, '');
  v_xOwnerListPG  := nvl(v_xOwnerListPG, '''public''');

  -- parse SQL owner-list into PL/SQL array (no quotes)
  v_xParseOwnerList(v_xOwnerListSQL);

------------------------------------------------------------------
-- SEQUENCES � generate PostgreSQL DDL to sync sequences values
------------------------------------------------------------------

addPrint('-- ============================================================');
addPrint('-- SEQUENCES - Oracle values exported as PostgreSQL DDL');
addPrint('-- ============================================================');
addPrint('');

    OPEN rc FOR
        'SELECT sequence_owner, sequence_name
           FROM dba_sequences
          WHERE sequence_owner IN (' || v_xOwnerListSQL || ')
          ORDER BY sequence_owner, sequence_name';

    LOOP
        FETCH rc INTO v_owner, v_seq;
        EXIT WHEN rc%NOTFOUND;

        EXECUTE IMMEDIATE
            'SELECT last_number, min_value, max_value, increment_by, cycle_flag, cache_size
               FROM dba_sequences
              WHERE sequence_owner = '''||v_owner||'''
                AND sequence_name  = '''||v_seq||''''
        INTO v_last, v_min, v_max, v_inc, v_cycle, v_cache;

        v_pg_schema := v_xPgSchema(v_owner);

        addPrint('-- ------------------------------------------------------------');
        addPrint('-- Sync sequence: ' || lower(v_owner||'.'||v_seq));
        addPrint('-- ------------------------------------------------------------');

        addPrint(
            'ALTER SEQUENCE ' || v_pg_schema || '.' || lower(v_seq) || chr(10) ||
            '    RESTART WITH ' || v_last || chr(10) ||
            '    INCREMENT BY ' || v_inc || chr(10) ||
            '    MINVALUE ' || v_min || chr(10) ||
            '    MAXVALUE ' || v_max || chr(10) ||
            '    ' || CASE WHEN v_cycle = 'Y' THEN 'CYCLE' ELSE 'NO CYCLE' END || chr(10) ||
            '    CACHE ' || v_cache || ';'
        );

        addPrint('');
    END LOOP;

    CLOSE rc;

end;


begin  /*  m  a  i  n  */

  dbms_lob.createtemporary(:v_gOutput, true);

  if :v_xErrorFlag = 1 then
    print('ERROR: Not have grant to view v$datafile');
    return;
  end if;

  if :v_xErrorFlag = 2 then
    print('ERROR: Not have grant to view v$tablespace');
    return;
  end if;

  if :v_xErrorFlag = 3 then
    print('ERROR: Not have grant to view dba_tablespaces');
    return;
  end if;

  if :v_xErrorFlag = 4 then
    print('ERROR: source database version must be 12.2+');
    return;
  end if;

  initParametersDefinition;
  parseCommandLine;

  print(v_gConfig);

  checkParameterValuesCorrect;
  
  generate_pg_sequence_script;

exception
  when ECommandLineEmpty        then
    print('ERROR: Parameters not defined, type key ''@&MAIN_SCRIPT_NAME HELP=Y'' for help');
    :v_xErrorFlag := 1; 
  when EParameterNameNotDefined then
    print('ERROR: Parameter name is empty before symbol ''=''');
    :v_xErrorFlag := 5; 
  when ECommandLineHelp         then
    printHelp;
    :v_xErrorFlag := 0; 
  when ENotCorrectTablespaces   then
    print('ERROR: ' || v_gErrorText);
    :v_xErrorFlag := 5; 
  when EDatafileNotFoundInBackupset then
    print('ERROR: ' || v_gErrorText);
    :v_xErrorFlag := 5; 
  when EAbort                   then
    :v_xErrorFlag := 5;

end;
/


prompt Done
prompt 
prompt 

begin
   if :v_xErrorFlag = 0 then
     dbms_output.put_line('Successfully finished.');

     return;
   end if;

   dbms_output.put_line('Finished with errors!');
end;
/

spool off


select :v_gReport_file as rep_file from dual;

set serveroutput on size unlimited
set trimspool on
set linesize 200
set pagesize 0
set wrap on

spool &REPORT_FILE

DECLARE
    v_clob   CLOB := :v_gOutput;
    v_len    PLS_INTEGER;
    v_pos    PLS_INTEGER := 1;
    v_next   PLS_INTEGER;
    v_line   VARCHAR2(32767);
BEGIN
    IF v_clob IS NULL THEN
        DBMS_OUTPUT.PUT_LINE('CLOB is empty');
        RETURN;
    END IF;

    v_len := DBMS_LOB.getlength(v_clob);

    WHILE v_pos <= v_len LOOP
        v_next := DBMS_LOB.INSTR(v_clob, CHR(10), v_pos);

        IF v_next = 0 THEN
            v_line := DBMS_LOB.SUBSTR(v_clob, v_len - v_pos + 1, v_pos);
            DBMS_OUTPUT.PUT_LINE(v_line);
            EXIT;
        ELSE
            v_line := DBMS_LOB.SUBSTR(v_clob, v_next - v_pos, v_pos);
            DBMS_OUTPUT.PUT_LINE(v_line);
            v_pos := v_next + 1; 
        END IF;
    END LOOP;
END;
/

spool off

set term off

set feedback off

define 1=" "
define 2=" "
define 3=" "
define 4=" "
define 5=" "
define 6=" "
define 7=" "
define 8=" "
define 9=" "
define 10=" "
define 11=" "
define 12=" "
define 13=" "
define 14=" "
define 15=" "
define 16=" "
define 17=" "
define 18=" "
define 19=" "
define 20=" "


set echo off 
define NOW_STR= 

column NOW_STR new_value NOW_STR

select
  to_char(sysdate,'dd.mm.yyyy hh24:mi:ss') as NOW_STR
from
  dual;

prompt PostgreSQL Sequence syncronizer: Release 1.0.0.0.0 - Production on &NOW_STR
prompt 
prompt Copyright (c) 2025, Igor Melnikov.  All rights reserved.                                                                
prompt
prompt Successfully initialized!

prompt 


set term on

exit;
