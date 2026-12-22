{
    Copyright (c) 1998-2002 by Florian Klaempfl

    Does parsing types for Free Pascal

    This program is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program; if not, write to the Free Software
    Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.

 ****************************************************************************
}
unit ptype;

{$i fpcdefs.inc}

interface

    uses
       globtype,cclasses,
       symtype,symdef,symbase;

    type
      TSingleTypeOption=(
        stoIsForwardDef,          { foward declaration         }
        stoAllowTypeDef,          { allow type definitions     }
        stoAllowSpecialization,   { allow type specialization  }
        stoParseClassParent       { parse of parent class type }
      );
      TSingleTypeOptions=set of TSingleTypeOption;

    procedure resolve_forward_types;

    { reads a string, file type or a type identifier }
    procedure single_type(out def:tdef;options:TSingleTypeOptions);
    { ... but rejects types that cannot be returned from functions }
    function result_type(options:TSingleTypeOptions):tdef;

    { helpers to build anonymous tuple records, exported for pexpr }
    function make_tuple_recdef:trecorddef;
    procedure add_tuple_field(recdef:trecorddef;const fname:TIDString;ftype:tdef);
    { parses a tuple type after `(` was consumed; false (nothing consumed)
      when the tokens do not form one. Exported for pgenutil }
    function try_consume_tuple_type(out def:tdef;genericdef:tstoreddef;genericlist:tfphashobjectlist):boolean;
    { bracket a structured type definition; end_struct_decl redoes the layout
      of tuples parsed inside it (see make_tuple_recdef) }
    procedure begin_struct_decl;
    procedure end_struct_decl;


    { reads any type declaration, where the resulting type will get name as type identifier }
    procedure read_named_type(var def:tdef;const newsym:tsym;genericdef:tstoreddef;genericlist:tfphashobjectlist;parseprocvardir:boolean;var hadtypetoken:boolean);

    { reads any type declaration }
    procedure read_anon_type(var def : tdef;parseprocvardir:boolean;genericdef:tstoreddef);

    { parse nested type declaration of the def (typedef) }
    procedure parse_nested_types(var def: tdef; isforwarddef,allowspecialization: boolean; currentstructstack: tfpobjectlist);


    { add a definition for a method to a record/objectdef that will contain
      all code for initialising typed constants (only for targets in
      systems.systems_typed_constants_node_init) }
    procedure add_typedconst_init_routine(def: tabstractrecorddef);

    { parse hint directives (platform, deprecated, ...) for a procdef }
    procedure maybe_parse_hint_directives(pd:tprocdef);

implementation

    uses
       { common }
       cutils,
       { global }
       globals,tokens,verbose,constexp,
       systems,
       { symtable }
       symconst,symsym,symtable,symcreat,
       defutil,defcmp,
{$ifdef jvm}
       jvmdef,
{$endif}
       { modules }
       fmodule,
       { pass 1 }
       node,
       nset,ncnv,ncon,nld,
       { parser }
       scanner,
       pbase,pexpr,pdecsub,pdecvar,pdecobj,pdecl,pgenutil,pparautl,procdefutil
{$ifdef jvm}
       ,pjvm
{$endif}
       ;


    procedure maybe_parse_hint_directives(pd:tprocdef);
      var
        dummysymoptions : tsymoptions;
        deprecatedmsg : pshortstring;
      begin
        if assigned(pd) then
          begin
            dummysymoptions:=pd.symoptions;
            deprecatedmsg:=pd.deprecatedmsg;
          end
        else
          begin
            dummysymoptions:=[];
            deprecatedmsg:=nil;
          end;
        while try_consume_hintdirective(dummysymoptions,deprecatedmsg) do
          consume(_SEMICOLON);
        if assigned(pd) then
          begin
            pd.symoptions:=pd.symoptions+dummysymoptions;
            if sp_has_deprecated_msg in dummysymoptions then
              pd.deprecatedmsg:=deprecatedmsg;
          end
        else
          stringdispose(deprecatedmsg);
      end;


    procedure resolve_forward_types;
      var
        i: longint;
        tmp,
        hpd,
        def : tdef;
        srsym  : tsym;
        srsymtable : TSymtable;
        hs : string;
        fileinfo : tfileposinfo;
      begin
        for i:=0 to current_module.checkforwarddefs.Count-1 do
          begin
            def:=tdef(current_module.checkforwarddefs[i]);
            case def.typ of
              pointerdef,
              classrefdef :
                begin
                  { classrefdef inherits from pointerdef }
                  hpd:=tabstractpointerdef(def).pointeddef;
                  { still a forward def ? }
                  if hpd.typ=forwarddef then
                   begin
                     { try to resolve the forward }
                     if not assigned(tforwarddef(hpd).tosymname) then
                       internalerror(200211201);
                     hs:=tforwarddef(hpd).tosymname^;
                     searchsym(upper(hs),srsym,srsymtable);
                     { we don't need the forwarddef anymore, dispose it }
                     hpd.free;
                     hpd := nil;
                     tabstractpointerdef(def).pointeddef:=nil; { if error occurs }
                     { was a type sym found ? }
                     if assigned(srsym) and
                        (srsym.typ=typesym) then
                      begin
                        if (sp_generic_dummy in srsym.symoptions) and
                            not (ttypesym(srsym).typedef.typ=undefineddef) and
                            assigned(def.owner.defowner) then
                          begin
                            { is the forward def part of a specialization? }
                            tmp:=tdef(def.owner.defowner);
                            while not tstoreddef(tmp).is_specialization and assigned(tmp.owner.defowner) do
                              tmp:=tdef(tmp.owner.defowner);
                            { if the genericdef of the specialization is the same as the
                              def the dummy points to, then update the found symbol }
                            if tstoreddef(tmp).is_specialization and
                                (tstoreddef(tmp).genericdef=ttypesym(srsym).typedef) then
                              srsym:=tstoreddef(tmp).typesym;
                          end;
                        tabstractpointerdef(def).pointeddef:=ttypesym(srsym).typedef;
                        { correctly set the generic/specialization flags and the genericdef }
                        if df_generic in tstoreddef(tabstractpointerdef(def).pointeddef).defoptions then
                          include(tstoreddef(def).defoptions,df_generic);
                        if df_specialization in tstoreddef(tabstractpointerdef(def).pointeddef).defoptions then
                          begin
                            include(tstoreddef(def).defoptions,df_specialization);
                            case def.typ of
                              pointerdef:
                                tstoreddef(def).genericdef:=cpointerdef.getreusable(tstoreddef(tabstractpointerdef(def).pointeddef).genericdef);
                              classrefdef:
                                tstoreddef(def).genericdef:=cclassrefdef.create(tstoreddef(tabstractpointerdef(def).pointeddef).genericdef);
                              else
                                internalerror(2016120901);
                            end;
                          end;
                        { avoid wrong unused warnings web bug 801 PM }
                        inc(ttypesym(srsym).refs);
                        { we need a class type for classrefdef }
                        if (def.typ=classrefdef) and
                           not(is_class(ttypesym(srsym).typedef)) and
                           not(is_objcclass(ttypesym(srsym).typedef)) and
                           not(is_javaclass(ttypesym(srsym).typedef)) then
                          MessagePos1(def.typesym.fileinfo,type_e_class_type_expected,ttypesym(srsym).typedef.typename);
                        { this could also be a generic dummy that was not
                          overridden with a specific type }
                        if (sp_generic_dummy in srsym.symoptions) and
                            (
                              (ttypesym(srsym).typedef.typ=undefineddef) or
                              (
                                { or an unspecialized generic symbol, which is
                                  the case for generics defined in non-Delphi
                                  modes }
                                tstoreddef(ttypesym(srsym).typedef).is_generic and
                                not defs_belong_to_same_generic(def,ttypesym(srsym).typedef)
                              )
                            ) then
                          begin
                            if assigned(def.typesym) then
                              fileinfo:=def.typesym.fileinfo
                            else
                              { this is the case for inline pointer declarations }
                              fileinfo:=srsym.fileinfo;
                            MessagePos(fileinfo,parser_e_no_generics_as_types);
                          end;
                      end
                     else
                      begin
                        Message1(sym_e_forward_type_not_resolved,hs);
                        { try to recover }
                        tabstractpointerdef(def).pointeddef:=generrordef;
                      end;
                   end;
                end;
              objectdef :
                begin
                  { give an error as the implementation may follow in an
                    other type block which is allowed by FPC modes }
                  if not(m_fpc in current_settings.modeswitches) and
                     (oo_is_forward in tobjectdef(def).objectoptions) then
                    MessagePos1(def.typesym.fileinfo,type_e_type_is_not_completly_defined,def.typename);
                  { generate specializations for generic forwarddefs }
                  if not (oo_is_forward in tobjectdef(def).objectoptions) and
                      tstoreddef(def).is_generic then
                    generate_specializations_for_forwarddef(def);
                 end;
              else
                internalerror(200811071);
            end;
          end;
        current_module.checkforwarddefs.clear;
      end;


    procedure id_type(var def : tdef;isforwarddef,checkcurrentrecdef,allowgenericsyms,allowunitsym:boolean;out srsym:tsym;out srsymtable:tsymtable;out is_specialize,is_unit_specific:boolean); forward;


    { def is the outermost type in which other types have to be searched

      isforward indicates whether the current definition can be a forward definition

      if assigned, currentstructstack is a list of tabstractrecorddefs that, from
      last to first, are child types of def that are not yet visible via the
      normal symtable searching routines because they are types that are currently
      being parsed (so using id_type on them after pushing def on the
      symtablestack would result in errors because they'd come back as errordef)
    }
    procedure parse_nested_types(var def: tdef; isforwarddef,allowspecialization: boolean; currentstructstack: tfpobjectlist);
      var
        t2: tdef;
        structstackindex: longint;
        srsym: tsym;
        srsymtable: tsymtable;
        oldsymtablestack: TSymtablestack;
        isspecialize,
        isunitspecific : boolean;
      begin
        if assigned(currentstructstack) then
          structstackindex:=currentstructstack.count-1
        else
          structstackindex:=-1;
        { handle types inside classes, e.g. TNode.TLongint }
        while (current_scanner.token=_POINT) do
          begin
             if is_class_or_object(def) or is_record(def) or is_java_class_or_interface(def) then
               begin
                 if (def.typ=objectdef) then
                   def:=find_real_class_definition(tobjectdef(def),false);
                 consume(_POINT);
                 if (structstackindex>=0) and
                    (tabstractrecorddef(currentstructstack[structstackindex]).objname^=current_scanner.pattern) then
                   begin
                     def:=tdef(currentstructstack[structstackindex]);
                     dec(structstackindex);
                     consume(_ID);
                   end
                 else
                   begin
                     structstackindex:=-1;
                     oldsymtablestack:=symtablestack;
                     symtablestack:=TSymtablestack.create;
                     symtablestack.push(tabstractrecorddef(def).symtable);
                     t2:=generrordef;
                     id_type(t2,isforwarddef,false,false,false,srsym,srsymtable,isspecialize,isunitspecific);
                     symtablestack.pop(tabstractrecorddef(def).symtable);
                     symtablestack.free;
                     symtablestack:=oldsymtablestack;
                     if isspecialize or
                         (
                           (m_implicit_generics in current_settings.modeswitches) and
                           (current_scanner.token=_LSHARPBRACKET)
                         ) then
                       begin
                         if not allowspecialization then
                           Message(parser_e_no_local_para_def);
                         generate_specialization(t2,isunitspecific,false,'',srsym.name,srsymtable);
                       end;
                     def:=t2;
                   end;
               end
             else
               break;
          end;
      end;


    function try_parse_structdef_nested_type(out def: tdef; basedef: tabstractrecorddef; isfowarddef: boolean): boolean;
      var
        structdef : tdef;
        structdefstack : tfpobjectlist;
      begin
         def:=nil;
         { use of current parsed object:
           classes, objects, records can be used also in themself }
         structdef:=basedef;
         structdefstack:=nil;
         while assigned(structdef) and (structdef.typ in [objectdef,recorddef]) do
           begin
             if (tabstractrecorddef(structdef).objname^=current_scanner.pattern) then
               begin
                 consume(_ID);
                 def:=structdef;
                 { we found the top-most match, now check how far down we can
                   follow }
                 structdefstack:=tfpobjectlist.create(false);
                 structdef:=basedef;
                 while (structdef<>def) do
                   begin
                     structdefstack.add(structdef);
                     structdef:=tabstractrecorddef(structdef.owner.defowner);
                   end;
                 parse_nested_types(def,isfowarddef,true,structdefstack);
                 structdefstack.free;
                 structdefstack := nil;
                 result:=true;
                 exit;
               end;
             structdef:=tdef(tabstractrecorddef(structdef).owner.defowner);
           end;
         result:=false;
      end;

    procedure id_type(var def : tdef;isforwarddef,checkcurrentrecdef,allowgenericsyms,allowunitsym:boolean;out srsym:tsym;out srsymtable:tsymtable;out is_specialize,is_unit_specific:boolean);
    { reads a type definition }
    { to a appropriating tdef, s gets the name of   }
    { the type to allow name mangling          }
      var
        not_a_type : boolean;
        pos : tfileposinfo;
        s,sorg : TIDString;
        t : ttoken;
      begin
         srsym:=nil;
         srsymtable:=nil;
         is_specialize:=false;
         is_unit_specific:=false;
         s:=current_scanner.pattern;
         sorg:=current_scanner.orgpattern;
         pos:=current_tokenpos;
         { use of current parsed object:
           classes, objects, records can be used also in themself }
         if checkcurrentrecdef and
            try_parse_structdef_nested_type(def,current_structdef,isforwarddef) then
           exit;
         if not allowunitsym and not (m_implicit_generics in current_settings.modeswitches) and (current_scanner.idtoken=_SPECIALIZE) then
           begin
             consume(_ID);
             is_specialize:=true;
             s:=current_scanner.pattern;
             sorg:=current_scanner.orgpattern;
             pos:=current_tokenpos;
           end;
         { Use the special searchsym_type that search only types }
         if not searchsym_type(s,srsym,srsymtable) then
           { for a good error message we need to know whether the symbol really did not exist or
             whether we found a non-type one }
           not_a_type:=searchsym(s,srsym,srsymtable)
         else
           not_a_type:=false;
         { handle unit specification like System.Writeln }
         if allowunitsym then
           is_unit_specific:=try_consume_unitsym(srsym,srsymtable,t,[cuf_consume_id,cuf_allow_specialize],is_specialize,s)
         else
           begin
             t:=_ID;
             is_unit_specific:=false;
           end;
         consume(t);
         if not_a_type then
           begin
             { reset the symbol and symtable to not leak any unexpected values }
             srsym:=nil;
             srsymtable:=nil;
           end;
         { Types are first defined with an error def before assigning
           the real type so check if it's an errordef. if so then
           give an error. Only check for typesyms in the current symbol
           table as forwarddef are not resolved directly }
         if assigned(srsym) and
            (srsym.typ=typesym) and
            ((ttypesym(srsym).typedef.typ=errordef) or
            (not allowgenericsyms and
            (ttypesym(srsym).typedef.typ=undefineddef) and
            not (sp_generic_para in srsym.symoptions) and
            not (sp_explicitrename in srsym.symoptions) and
            not assigned(srsym.owner.defowner) and
            { use df_generic instead of is_generic to allow aliases in nested types as well }
            not (df_generic in tstoreddef(srsym.owner.defowner).defoptions))) then
          begin
            Message1(type_e_type_is_not_completly_defined,ttypesym(srsym).realname);
            def:=generrordef;
            exit;
          end;
         { are we parsing a possible forward def ? }
         if isforwarddef and
            not(is_unit_specific) then
           begin
             def:=cforwarddef.create(sorg,pos);
             exit;
           end;
         { unknown sym ? }
         if not assigned(srsym) and not not_a_type then
          begin
            Message1(sym_e_id_not_found,sorg);
            def:=generrordef;
            exit;
          end;
         { type sym ? }
         if not_a_type or (srsym.typ<>typesym) then
          begin
            Message(type_e_type_id_expected);
            def:=generrordef;
            exit;
          end;
         { Give an error when referring to an errordef }
         if (ttypesym(srsym).typedef.typ=errordef) then
          begin
            Message(sym_e_error_in_type_def);
            def:=generrordef;
            exit;
          end;
         { In non-Delphi modes the class/record name of a generic might be used
           in the declaration of sub types without type parameters; in that case
           we need to check by name as the link from the dummy symbol to the
           current type is not yet established }
         if (sp_generic_dummy in srsym.symoptions) and
             assigned(current_structdef) and
             (df_generic in current_structdef.defoptions) and
             (ttypesym(srsym).typedef.typ=undefineddef) and
             not (m_implicit_generics in current_settings.modeswitches) then
           begin
             def:=get_generic_in_hierarchy_by_name(srsym,current_structdef);
             if assigned(def) then
               exit;
           end;
        def:=ttypesym(srsym).typedef;
      end;


    procedure single_type(out def:tdef;options:TSingleTypeOptions);

       function handle_dummysym(sym:tsym):tdef;
         begin
           sym:=resolve_generic_dummysym(sym.name);
           if assigned(sym) and
               not (sp_generic_dummy in sym.symoptions) and
               (sym.typ=typesym) then
             result:=ttypesym(sym).typedef
           else
             begin
               Message(parser_e_no_generics_as_types);
               result:=generrordef;
             end;
         end;

       var
         t2 : tdef;
         isunitspecific,
         isspecialize,
         dospecialize,
         again : boolean;
         srsym : tsym;
         srsymtable : tsymtable;
         symname : tsymstr;
       begin
         dospecialize:=false;
         isunitspecific:=false;
         srsymtable:=nil;
         srsym:=nil;
         repeat
           again:=false;
             case current_scanner.token of
               _STRING:
                 string_dec(def,stoAllowTypeDef in options);
               _FILE:
                 begin
                    consume(_FILE);
                    if (current_scanner.token=_OF) then
                      begin
                         if not(stoAllowTypeDef in options) then
                           Message(parser_e_no_local_para_def);
                         consume(_OF);
                         single_type(t2,[stoAllowTypeDef]);
                         if is_managed_type(t2) then
                           Message(parser_e_no_refcounted_typed_file);
                         def:=cfiledef.createtyped(t2);
                      end
                    else
                      def:=cfiletype;
                 end;

               _ID:
                 begin
                   { `future of T` / bare `future` - contextual: only when the
                     modeswitch is on and `future` leads a type. lowers to the
                     synthesized future interface (voidtype payload for bare
                     `future`) }
                   if (m_asyncawait in current_settings.modeswitches) and
                      (current_scanner.pattern='FUTURE') then
                     begin
                       consume(_ID);
                       if try_to_consume(_OF) then
                         begin
                           single_type(t2,[stoAllowTypeDef]);
                           def:=get_future_intf_def(t2);
                         end
                       else
                         def:=get_future_intf_def(nil);
                     end
                   else
                   if not (m_implicit_generics in current_settings.modeswitches) and try_to_consume(_SPECIALIZE) then
                     begin
                       if ([stoAllowSpecialization,stoAllowTypeDef] * options = []) then
                         begin
                           Message(parser_e_no_local_para_def);

                           { try to recover }
                           while current_scanner.token<>_SEMICOLON do
                             consume(current_scanner.token);
                           def:=generrordef;
                         end
                       else
                         begin
                           dospecialize:=true;
                           again:=true;
                         end;
                     end
                   else
                     begin
                       id_type(def,stoIsForwardDef in options,true,true,not dospecialize or ([stoAllowSpecialization,stoAllowTypeDef]*options=[]),srsym,srsymtable,isspecialize,isunitspecific);
                       if isspecialize and dospecialize then
                         internalerror(2015021301);
                       if isspecialize then
                         dospecialize:=true;
                       parse_nested_types(def,stoIsForwardDef in options,[stoAllowSpecialization,stoAllowTypeDef]*options<>[],nil);
                     end;
                 end;

               _LKLAMMER:
                 { tuple type, e.g. (Integer, String); needs modeswitch TUPLES }
                 if m_tuples in current_settings.modeswitches then
                   begin
                     consume(_LKLAMMER);
                     if not try_consume_tuple_type(def,nil,nil) then
                       begin
                         Message(parser_e_tuple_needs_type);
                         { skip remaining tokens to ) }
                         while not(current_scanner.token in [_RKLAMMER,_SEMICOLON,_EOF]) do
                           consume(current_scanner.token);
                         if current_scanner.token=_RKLAMMER then
                           consume(_RKLAMMER);
                         def:=generrordef;
                       end;
                   end
                 else
                   begin
                     message(type_e_type_id_expected);
                     def:=generrordef;
                   end;

               _TYPE:
                 begin
                   consume(_TYPE);
                   { unleashed: Type(expr) intrinsic in type position. yields the
                     static type of expr without evaluating it. }
                   if (m_unleashed in current_settings.modeswitches) and
                      (current_scanner.token=_LKLAMMER) then
                     def:=parse_type_intrinsic_body
                   { "type of <operand>" }
                   else if m_type_inquiry in current_settings.modeswitches then
                     begin
                       { the operator returns a def, not a reference to a type
                         symbol, so srsym stays nil and none of the
                         specialization and generic dummy symbol handling
                         below applies }
                       def:=parse_type_inquiry(true);
                       exit;
                     end
                   else
                     begin
                       message(type_e_type_id_expected);
                       def:=generrordef;
                     end;
                 end;

               else
                 begin
                   message(type_e_type_id_expected);
                   def:=generrordef;
                 end;
            end;
        until not again;
        if ([stoAllowSpecialization,stoAllowTypeDef] * options <> []) and
           (m_implicit_generics in current_settings.modeswitches) then
          dospecialize:=current_scanner.token in [_LSHARPBRACKET,_LT];
        if dospecialize and
            (def.typ=forwarddef) then
          begin
            if not assigned(srsym) or not (srsym.typ=typesym) then
              begin
                Message1(type_e_type_is_not_completly_defined,def.typename);
                def:=generrordef;
                dospecialize:=false;
              end;
          end;
        { recover from error? }
        if def.typ=errordef then
          begin
            while (current_scanner.token<>_SEMICOLON) and (current_scanner.token<>_RKLAMMER) do
              consume(current_scanner.token);
          end
        else if dospecialize then
          begin
            if def.typ=forwarddef then
              def:=ttypesym(srsym).typedef;
            if assigned(srsym) then
              symname:=srsym.name
            else if assigned(def.typesym) then
              begin
                symname:=def.typesym.name;
                srsymtable:=def.typesym.owner;
              end
            else if (def.typ=objectdef) then
              begin
                symname:=tobjectdef(def).objname^;
                if assigned(def.owner) then
                  srsymtable:=def.owner
                else
                  srsymtable:=symtablestack.top;
              end
            else
              symname:='';
            generate_specialization(def,isunitspecific,stoParseClassParent in options,'',symname,srsymtable);
            parse_nested_types(def,stoIsForwardDef in options,[stoAllowSpecialization,stoAllowTypeDef]*options<>[],nil);
          end
        else
          begin
            if assigned(current_specializedef) and (def=current_specializedef.genericdef) then
              begin
                def:=current_specializedef
              end
            else if (def=current_genericdef) then
              begin
                def:=current_genericdef
              end
            { when parsing a nested specialization in non-Delphi mode it might
              use the name of the topmost generic without type paramaters, thus
              def will contain the generic definition, but we need a reference
              to the specialization of that generic }
            { TODO : only in non-Delphi modes? }
            else if assigned(current_structdef) and
                (df_specialization in current_structdef.defoptions) and
                return_specialization_of_generic(current_structdef,def,t2) then
              begin
                def:=t2
              end
            else if tstoreddef(def).is_generic and
                not
                  (
                    parse_generic and
                    (
                      { if this is a generic parameter than it has already been checked that this is
                        a valid usage of a generic }
                      (sp_generic_para in srsym.symoptions) or
                      (
                        (current_genericdef.typ in [recorddef,objectdef]) and
                        (
                          { if both defs belong to the same generic (e.g. both are
                            subtypes) then we must allow the usage }
                          defs_belong_to_same_generic(def,current_genericdef) or
                          { this is needed to correctly resolve "type Foo=SomeGeneric<T>"
                            declarations inside a generic }
                          sym_is_owned_by(srsym,tabstractrecorddef(current_genericdef).symtable)
                        )
                      )
                    )
                  )
                then
              begin
                def:=handle_dummysym(srsym);
              end
            else if (def.typ=undefineddef) and
                (sp_generic_dummy in srsym.symoptions) then
              begin
                if parse_generic and
                    (current_genericdef.typ in [recorddef,objectdef]) and
                    (Pos(upper(srsym.realname),tabstractrecorddef(current_genericdef).objname^)=1) then
                  begin
                    if m_implicit_generics in current_settings.modeswitches then
                      begin
                        def:=handle_dummysym(srsym);
                      end
                    else
                      def:=current_genericdef;
                  end
                else
                  begin
                    def:=handle_dummysym(srsym);
                  end;
              end
            else if is_classhelper(def) and
                not (stoParseClassParent in options) then
              begin
                Message(parser_e_no_category_as_types);
                def:=generrordef
              end
          end;
      end;


    function result_type(options:TSingleTypeOptions):tdef;
      var
        old_block_type : tblock_type;
      begin
        { unleashed: inline `array of X` / `packed array ...` / `bitpacked
          array ...` as a function result goes through read_anon_type; classic
          modes keep requiring a named type identifier (stock FPC behaviour) }
        if m_unleashed in current_settings.modeswitches then
          begin
            { scanned like a var section, so that `^T` right after `<` in
              a specialization is a pointer type and not a control char }
            old_block_type:=block_type;
            block_type:=bt_var_type;
            if current_scanner.token in [_ARRAY,_PACKED,_BITPACKED] then
              read_anon_type(result,false,nil)
            else
              single_type(result,options);
            block_type:=old_block_type;
          end
        else
          single_type(result,options);
        { file types cannot be function results }
        if result.typ=filedef then
          message(parser_e_illegal_function_result);
      end;


    var
      pending_tuple_relayouts : tfplist;
      struct_decl_depth : longint;

    { creates an anonymous internal record to back a tuple type }
    function make_tuple_recdef:trecorddef;
      begin
        result:=crecorddef.create_global_internal('',
          current_settings.packrecords,
          current_settings.alignment.recordalignmin);
        { let init/fini RTTI be emitted if the tuple has managed fields }
        exclude(result.defstates,ds_init_table_written);
        exclude(result.defstates,ds_rtti_table_written);
        include(result.defoptions,df_tuple);
        { a tuple parsed inside a structured type's definition (e.g. in a
          method signature) can reference the host type before its size is
          final; schedule a layout recalculation for when it completes.
          Only while a definition is actually being parsed: current_structdef
          alone also covers method implementations, and entries made there
          would never be consumed and dangle past the end of the module }
        if struct_decl_depth>0 then
          begin
            if not assigned(pending_tuple_relayouts) then
              pending_tuple_relayouts:=tfplist.create;
            pending_tuple_relayouts.add(result);
          end;
      end;


    procedure begin_struct_decl;
      begin
        inc(struct_decl_depth);
      end;


    procedure end_struct_decl;
      var
        i : longint;
      begin
        dec(struct_decl_depth);
        if not assigned(pending_tuple_relayouts) then
          exit;
        { backwards: a nested tuple is registered after its enclosing one and
          must be relayouted first so the parent sees its final size }
        for i:=pending_tuple_relayouts.count-1 downto 0 do
          tabstractrecordsymtable(trecorddef(pending_tuple_relayouts[i]).symtable).relayoutfields;
        { once no definition is in progress anymore all sizes are final, so
          the list can be dropped }
        if struct_decl_depth=0 then
          pending_tuple_relayouts.clear;
      end;


    { adds a field to a tuple record def with the given name and type }
    procedure add_tuple_field(recdef:trecorddef;const fname:TIDString;ftype:tdef);
      var
        fs : tfieldvarsym;
      begin
        { a tuple element is stored by value, which a bare flexible array
          or a FAM-record cannot be }
        if is_flexible_array(ftype) then
          begin
            Message(parser_e_fam_outside_record);
            ftype:=generrordef;
          end
        else if record_has_flexible_array_field(ftype) then
          begin
            Message1(parser_e_fam_record_nested,ftype.typename);
            ftype:=generrordef;
          end;
        fs:=cfieldvarsym.create(fname,vs_value,ftype,[]);
        trecordsymtable(recdef.symtable).insertsym(fs);
        trecordsymtable(recdef.symtable).addfield(fs,vis_public);
      end;


    { parses a positional tuple body after _LKLAMMER was consumed }
    { a procedural or `reference to` field type of a tuple needs the same
      finishing as a record field: the function reference becomes its
      interface and the calling convention completes the parameter list }
    procedure finish_tuple_field_type(var def:tdef);
      begin
        if ((def.typ=procvardef) or is_funcref(def)) and (def.typesym=nil) then
          begin
            if (def.typ=procvardef) and (po_is_function_ref in tprocvardef(def).procoptions) then
              begin
                if not (m_function_references in current_settings.modeswitches) and
                    not (po_is_block in tprocvardef(def).procoptions) then
                  Message(sym_e_error_in_type_def)
                else
                  begin
                    adjust_funcref(def,nil,nil);
                    if current_scanner.replay_stack_depth=0 then
                      def.register_def;
                  end;
              end;
            handle_calling_convention(def,hcc_default_actions_intf);
          end;
      end;


    function positional_tuple_type(recdef:trecorddef):tdef;
      var
        elemdef    : tdef;
        fieldcount : longint;
      begin
        fieldcount:=0;
        repeat
          inc(fieldcount);
          read_anon_type(elemdef,false,nil);
          finish_tuple_field_type(elemdef);
          add_tuple_field(recdef,'_'+tostr(fieldcount),elemdef);
        until not try_to_consume(_COMMA);

        consume(_RKLAMMER);
        trecordsymtable(recdef.symtable).addalignmentpadding;

        if fieldcount<2 then
          begin
            Message(parser_e_illegal_expression);
            result:=generrordef;
          end
        else
          result:=recdef;
      end;


    { parses a named tuple body after _LKLAMMER was consumed.
      Syntax: name (, name)* : type (; name (, name)* : type)* ) }
    function named_tuple_type(recdef:trecorddef):tdef;
      var
        grouptype : tdef;
        groupnames : array of TIDString;
        groupcount : longint;
        totalfields : longint;
        i : longint;
      begin
        totalfields:=0;
        setlength(groupnames,4);
        repeat
          groupcount:=0;
          repeat
            if groupcount>=length(groupnames) then
              setlength(groupnames,length(groupnames)*2);
            groupnames[groupcount]:=current_scanner.orgpattern;
            inc(groupcount);
            consume(_ID);
          until not try_to_consume(_COMMA);

          consume(_COLON);
          read_anon_type(grouptype,false,nil);
          finish_tuple_field_type(grouptype);

          for i:=0 to groupcount-1 do
            add_tuple_field(recdef,groupnames[i],grouptype);
          inc(totalfields,groupcount);
        until not try_to_consume(_SEMICOLON);

        consume(_RKLAMMER);
        trecordsymtable(recdef.symtable).addalignmentpadding;

        if totalfields<2 then
          begin
            Message(parser_e_illegal_expression);
            result:=generrordef;
          end
        else
          result:=recdef;
      end;


    { parses a tuple body after _LKLAMMER was consumed into a fresh record.
      genericdef/genericlist are those of read_named_type: a generic tuple
      alias, or a specialization of one, keeps its type parameters in the
      tuple's own symtable like a generic array does }
    function tuple_type(named:boolean;genericdef:tstoreddef;genericlist:tfphashobjectlist):tdef;
      var
        recdef : trecorddef;
        old_current_structdef : tabstractrecorddef;
        old_current_genericdef,
        old_current_specializedef : tstoreddef;
        old_parse_generic : boolean;
      begin
        recdef:=make_tuple_recdef;
        old_current_structdef:=current_structdef;
        old_current_genericdef:=current_genericdef;
        old_current_specializedef:=current_specializedef;
        old_parse_generic:=parse_generic;
        if assigned(genericlist) then
          begin
            if assigned(genericdef) then
              current_specializedef:=recdef
            else
              current_genericdef:=recdef;
            { the type parameters are strict private members of the tuple,
              so lookups inside the body need it as the context struct }
            current_structdef:=recdef;
            symtablestack.push(recdef.symtable);
            insert_generic_parameter_types(recdef,genericdef,genericlist,false);
            if old_parse_generic then
              include(recdef.defoptions,df_generic);
            parse_generic:=(df_generic in recdef.defoptions);
            if parse_generic and not assigned(current_genericdef) then
              current_genericdef:=old_current_genericdef;
          end;
        if named then
          result:=named_tuple_type(recdef)
        else
          result:=positional_tuple_type(recdef);
        if assigned(genericlist) then
          begin
            symtablestack.pop(recdef.symtable);
            parse_generic:=old_parse_generic;
            current_structdef:=old_current_structdef;
            current_genericdef:=old_current_genericdef;
            current_specializedef:=old_current_specializedef;
          end;
      end;


    { orchestrator for tuple parsing after _LKLAMMER was consumed. Returns
      true and sets def if a tuple was parsed; false means caller should
      try to parse the construct as something else (an anonymous enum).
      Uses scanner token recording/replay to peek past identifier lists
      before committing to the tuple path. }
    function try_consume_tuple_type(out def:tdef;genericdef:tstoreddef;genericlist:tfphashobjectlist):boolean;
      var
        srsym : tsym;
        srsymtable : tsymtable;
        buf : tdynamicarray;
        istype,named : boolean;
      begin
        def:=nil;
        case current_scanner.token of
          _STRING,_FILE,_ARRAY,_RECORD,_CARET,_SET,_PACKED,_BITPACKED:
            begin
              def:=tuple_type(false,genericdef,genericlist);
              exit(true);
            end;
          _ID:
            { searchsym_type also returns consts and vars, so check the symbol
              really names a type before committing to the tuple path. a type
              name may still be a field name (`(text: string; n: integer)`),
              so the `name [, name]:` peek below decides for it too. a type
              parameter of the tuple itself is not in scope yet, so it is
              looked up in the parameter list }
            istype:=(searchsym_type(current_scanner.pattern,srsym,srsymtable) and
               (srsym.typ in [typesym,unitsym,namespacesym])) or
               (assigned(genericlist) and assigned(genericlist.find(current_scanner.pattern)));
          else
            exit(false);
        end;

        { _ID that is not a type: named tuple vs enum. If the scanner is
          already recording tokens (generic declaration context), nested
          recording would internalerror, so assume named tuple and let the
          named parser surface a clear error if we guessed wrong. }
        if current_scanner.is_recording_tokens then
          named:=not istype
        else
          begin
            buf:=tdynamicarray.create(64);
            current_scanner.startrecordtokens(buf);
            while current_scanner.token=_ID do
              begin
                consume(_ID);
                if current_scanner.token<>_COMMA then
                  break;
                consume(_COMMA);
              end;
            current_scanner.stoprecordtokens;
            named:=current_scanner.token=_COLON;
            current_scanner.startreplaytokens(buf,false);
            { not a named tuple - a type name starts a positional tuple,
              anything else falls through to enum parsing }
            if not named and not istype then
              exit(false);
          end;
        def:=tuple_type(named,genericdef,genericlist);
        result:=true;
      end;


    procedure parse_record_members(recsym:tsym);

      function IsAnonOrLocal: Boolean;
        begin
          result:=(current_structdef.objname^='') or
                  not(symtablestack.stack^.next^.symtable.symtabletype in [globalsymtable,staticsymtable,objectsymtable,recordsymtable]);
        end;

      var
        pd : tprocdef;
        oldparse_only: boolean;
        member_blocktype : tblock_type;
        hadgeneric,
        fields_allowed, is_classdef, classfields, threadvarfields: boolean;
        vdoptions: tvar_dec_options;
        rtti_attrs_def: trtti_attribute_list;
        fldCount : Integer;
        attr_element_count : Integer;

      procedure check_unbound_attributes;
        begin
          if assigned(rtti_attrs_def) and (rtti_attrs_def.get_attribute_count>0) then
            Message1(parser_e_unbound_attribute,trtti_attribute(rtti_attrs_def.rtti_attributes[0]).typesym.prettyname);
          rtti_attrs_def.free;
          rtti_attrs_def:=nil;
        end;

      begin
        { empty record declaration ? }
        if (current_scanner.token=_SEMICOLON) then
          Exit;

        current_structdef.symtable.currentvisibility:=vis_public;
        fields_allowed:=true;
        is_classdef:=false;
        hadgeneric:=false;
        classfields:=false;
        threadvarfields:=false;
        member_blocktype:=bt_general;
        rtti_attrs_def := nil;
        repeat
          { composablerecords: a SIZE/BITSIZE/ALIGN/BITALIGN id that the
            pre-body modifier parser ended up reclassifying as a field name
            is sitting in the bridge global; route it to the regular
            field-decl path before the case dispatcher (which is keyed on
            _ID and would otherwise hit the default "ident expected" error
            on the `:` / `,` / `;` we are now sitting on). }
          if composable_pre_consumed_field_name<>'' then
            begin
              check_unbound_attributes;
              vdoptions:=[vd_record];
              if classfields then
                include(vdoptions,vd_class);
              if not (m_implicit_generics in current_settings.modeswitches) then
                include(vdoptions,vd_check_generic);
              if threadvarfields then
                include(vdoptions,vd_threadvar);
              fldCount:=current_structdef.symtable.SymList.Count;
              read_record_fields(vdoptions,nil,nil,hadgeneric,attr_element_count);
              if assigned(rtti_attrs_def) then
                begin
                  while attr_element_count>1 do
                    begin
                      trtti_attribute_list.copyandbind(rtti_attrs_def,(current_structdef.symtable.SymList[fldCount] as tfieldvarsym).rtti_attribute_list);
                      inc(fldCount);
                      dec(attr_element_count);
                    end;
                  if fldCount<current_structdef.symtable.SymList.Count then
                    trtti_attribute_list.bind(rtti_attrs_def,(current_structdef.symtable.SymList[fldCount] as tfieldvarsym).rtti_attribute_list);
                end;
              continue;
            end;
          case current_scanner.token of
            _TYPE :
              begin
                check_unbound_attributes;
                consume(_TYPE);
                member_blocktype:=bt_type;

                { local and anonymous records can not have inner types. skip top record symtable }
                if IsAnonOrLocal then
                  Message(parser_e_no_types_in_local_anonymous_records);
              end;
            _VAR :
              begin
                check_unbound_attributes;
                consume(_VAR);
                fields_allowed:=true;
                member_blocktype:=bt_general;
                classfields:=is_classdef;
                threadvarfields:=false;
                is_classdef:=false;
              end;
            _THREADVAR :
              begin
                check_unbound_attributes;
                if not is_classdef then
                  begin
                    message(parser_e_threadvar_must_be_class);
                    { for error recovery we enforce class fields }
                    is_classdef:=true;
                  end;
                consume(_THREADVAR);
                fields_allowed:=true;
                member_blocktype:=bt_general;
                classfields:=is_classdef;
                threadvarfields:=true;
                is_classdef:=false;
              end;
            _CONST:
              begin
                check_unbound_attributes;
                consume(_CONST);
                member_blocktype:=bt_const;

                { local and anonymous records can not have constants. skip top record symtable }
                if IsAnonOrLocal then
                  Message(parser_e_no_consts_in_local_anonymous_records);
              end;
            _ID, _CASE, _OPERATOR :
              begin
                case current_scanner.idtoken of
                  _PRIVATE :
                    begin
                      check_unbound_attributes;
                       consume(_PRIVATE);
                       current_structdef.symtable.currentvisibility:=vis_private;
                       include(current_structdef.objectoptions,oo_has_private);
                       fields_allowed:=true;
                       is_classdef:=false;
                       classfields:=false;
                       threadvarfields:=false;
                       member_blocktype:=bt_general;
                     end;
                   _PROTECTED :
                     begin
                       check_unbound_attributes;
                       Message1(parser_e_not_allowed_in_record,tokeninfo^[_PROTECTED].str);
                       consume(_PROTECTED);
                       current_structdef.symtable.currentvisibility:=vis_protected;
                       include(current_structdef.objectoptions,oo_has_protected);
                       fields_allowed:=true;
                       is_classdef:=false;
                       classfields:=false;
                       threadvarfields:=false;
                       member_blocktype:=bt_general;
                     end;
                   _PUBLIC :
                     begin
                       check_unbound_attributes;
                       consume(_PUBLIC);
                       current_structdef.symtable.currentvisibility:=vis_public;
                       fields_allowed:=true;
                       is_classdef:=false;
                       classfields:=false;
                       threadvarfields:=false;
                       member_blocktype:=bt_general;
                     end;
                   _PUBLISHED :
                     begin
                       check_unbound_attributes;
                       Message(parser_e_no_record_published);
                       consume(_PUBLISHED);
                       current_structdef.symtable.currentvisibility:=vis_published;
                       fields_allowed:=true;
                       is_classdef:=false;
                       classfields:=false;
                       threadvarfields:=false;
                       member_blocktype:=bt_general;
                     end;
                   _STRICT :
                     begin
                        consume(_STRICT);
                        if current_scanner.token=_ID then
                          begin
                            case current_scanner.idtoken of
                              _PRIVATE:
                                begin
                                  consume(_PRIVATE);
                                  current_structdef.symtable.currentvisibility:=vis_strictprivate;
                                  include(current_structdef.objectoptions,oo_has_strictprivate);
                                end;
                              _PROTECTED:
                                begin
                                  { "strict protected" is not allowed for records }
                                  Message1(parser_e_not_allowed_in_record,tokeninfo^[_STRICT].str+' '+tokeninfo^[_PROTECTED].str);
                                  consume(_PROTECTED);
                                  current_structdef.symtable.currentvisibility:=vis_strictprotected;
                                  include(current_structdef.objectoptions,oo_has_strictprotected);
                                end;
                              else
                                message(parser_e_protected_or_private_expected);
                            end;
                          end
                        else
                          message(parser_e_protected_or_private_expected);
                        fields_allowed:=true;
                        is_classdef:=false;
                        classfields:=false;
                        threadvarfields:=false;
                        member_blocktype:=bt_general;
                     end
                    else
                    if is_classdef and (current_scanner.idtoken=_OPERATOR) then
                      begin
                        check_unbound_attributes;
                        pd:=parse_record_method_dec(current_structdef,is_classdef,false);
                        fields_allowed:=false;
                        is_classdef:=false;
                      end
                    else
                      begin
                        if member_blocktype=bt_general then
                          begin
                            if (current_scanner.idtoken=_GENERIC) and
                                not (m_implicit_generics in current_settings.modeswitches) and
                                not fields_allowed then
                              begin
                                if hadgeneric then
                                  Message(parser_e_procedure_or_function_expected);
                                consume(_ID);
                                hadgeneric:=true;
                                if not (current_scanner.token in [_PROCEDURE,_FUNCTION,_CLASS]) then
                                  Message(parser_e_procedure_or_function_expected);
                              end
                            else
                              begin
                                if (not fields_allowed)and(current_scanner.idtoken<>_CASE) then
                                  Message(parser_e_field_not_allowed_here);
                                vdoptions:=[vd_record];
                                { a method/property ends the `class var`
                                  section (fields_allowed is cleared), so a
                                  variant part after it is instance layout
                                  again, not a static overlay }
                                if classfields and fields_allowed then
                                  include(vdoptions,vd_class);
                                if not (m_implicit_generics in current_settings.modeswitches) then
                                  include(vdoptions,vd_check_generic);
                                if threadvarfields then
                                  include(vdoptions,vd_threadvar);
                                fldCount:=current_structdef.symtable.SymList.Count;
                                read_record_fields(vdoptions,nil,nil,hadgeneric,attr_element_count);
                                {
                                  attr_element_count returns the number of fields to which the attribute must be applied.
                                  For
                                  [someattr]
                                  a : integer;
                                  b : integer;
                                  attr_element_count returns 1. For
                                  [someattr]
                                  a, b : integer;
                                  it returns 2.
                                  Basically the number of variables before the first colon.
                                }
                                if assigned(rtti_attrs_def) then
                                  begin
                                  While (attr_element_count>1) do
                                    begin
                                    trtti_attribute_list.copyandbind(rtti_attrs_def,(current_structdef.symtable.SymList[fldCount] as tfieldvarsym).rtti_attribute_list);
                                    inc(fldcount);
                                    dec(attr_element_count);
                                    end;
                                  if fldCount<current_structdef.symtable.SymList.Count then
                                    trtti_attribute_list.bind(rtti_attrs_def,(current_structdef.symtable.SymList[fldCount] as tfieldvarsym).rtti_attribute_list);
                                  end;
                              end;
                          end
                        else if member_blocktype=bt_type then
                          types_dec(true,hadgeneric, rtti_attrs_def)
                        else if member_blocktype=bt_const then
                          consts_dec(true,true,hadgeneric)
                        else
                          internalerror(201001110);
                      end;
                end;
              end;
            _PROPERTY :
              begin
                if IsAnonOrLocal then
                  Message(parser_e_no_properties_in_local_anonymous_records);
                struct_property_dec(is_classdef, rtti_attrs_def);
                fields_allowed:=false;
                is_classdef:=false;
              end;
            _CLASS:
              begin
                check_unbound_attributes;
                is_classdef:=false;
                { read class method/field/property }
                consume(_CLASS);
                { class modifier is only allowed for procedures, functions, }
                { constructors, destructors, fields and properties          }
                if (hadgeneric and not (current_scanner.token in [_FUNCTION,_PROCEDURE])) or
                    (not hadgeneric and (not ((current_scanner.token in [_FUNCTION,_PROCEDURE,_PROPERTY,_VAR,_OPERATOR,_THREADVAR]) or (current_scanner.token=_DESTRUCTOR) or (current_scanner.token=_CONSTRUCTOR)) and
                   not((current_scanner.token=_ID) and (current_scanner.idtoken=_OPERATOR)))) then
                  Message(parser_e_procedure_or_function_expected);

                if IsAnonOrLocal then
                  Message(parser_e_no_class_in_local_anonymous_records);

                is_classdef:=true;
              end;
            _PROCEDURE,
            _FUNCTION:
              begin
                if IsAnonOrLocal then
                  Message(parser_e_no_methods_in_local_anonymous_records);
                pd:=parse_record_method_dec(current_structdef,is_classdef,hadgeneric);
                if assigned(rtti_attrs_def) then
                  begin
                  trtti_attribute_list.bind(rtti_attrs_def,pd.rtti_attribute_list);
                  rtti_attrs_def:=Nil;
                  end;
                hadgeneric:=false;
                fields_allowed:=false;
                is_classdef:=false;
              end;
            _CONSTRUCTOR :
              begin
                check_unbound_attributes;
                if IsAnonOrLocal then
                  Message(parser_e_no_methods_in_local_anonymous_records);
                if not is_classdef and (current_structdef.symtable.currentvisibility <> vis_public) then
                  Message(parser_w_constructor_should_be_public);

                { only 1 class constructor is allowed }
                if is_classdef and (oo_has_class_constructor in current_structdef.objectoptions) then
                  Message1(parser_e_only_one_class_constructor_allowed, current_structdef.objrealname^);

                oldparse_only:=parse_only;
                parse_only:=true;
                if is_classdef then
                  pd:=class_constructor_head(current_structdef)
                else
                  begin
                    pd:=constructor_head;
                    if pd.minparacount = 0 then
                      MessagePos(pd.procsym.fileinfo,parser_e_no_parameterless_constructor_in_records);
                  end;

                parse_only:=oldparse_only;
                fields_allowed:=false;
                is_classdef:=false;
              end;
            _DESTRUCTOR :
              begin
                check_unbound_attributes;
                if IsAnonOrLocal then
                  Message(parser_e_no_methods_in_local_anonymous_records);
                if not is_classdef then
                  Message(parser_e_no_destructor_in_records);

                { only 1 class destructor is allowed }
                if is_classdef and (oo_has_class_destructor in current_structdef.objectoptions) then
                  Message1(parser_e_only_one_class_destructor_allowed, current_structdef.objrealname^);

                oldparse_only:=parse_only;
                parse_only:=true;
                if is_classdef then
                  pd:=class_destructor_head(current_structdef)
                else
                  pd:=destructor_head;

                parse_only:=oldparse_only;
                fields_allowed:=false;
                is_classdef:=false;
              end;
            _LECKKLAMMER:
              begin
                if m_prefixed_attributes in current_settings.modeswitches then
                  parse_rttiattributes(rtti_attrs_def)
                else
                  consume(_ID);
              end;
            _END :
              begin
{$ifdef jvm}
                add_java_default_record_methods_intf(trecorddef(current_structdef));
{$endif}
                if target_info.system in systems_typed_constants_node_init then
                  add_typedconst_init_routine(current_structdef);
                consume(_END);
                break;
              end;
            _RECORD,
            _PACKED,
            _BITPACKED :
              begin
                { inline anonymous record (any flavour: plain / packed /
                  bitpacked) as a member - delegate to read_record_fields
                  where the composablerecords hook picks it up }
                if not (m_composable_records in current_settings.modeswitches) then
                  consume(_ID)
                else
                  begin
                    if not fields_allowed then
                      Message(parser_e_field_not_allowed_here);
                    check_unbound_attributes;
                    vdoptions:=[vd_record];
                    if classfields then
                      include(vdoptions,vd_class);
                    if not (m_implicit_generics in current_settings.modeswitches) then
                      include(vdoptions,vd_check_generic);
                    if threadvarfields then
                      include(vdoptions,vd_threadvar);
                    read_record_fields(vdoptions,nil,nil,hadgeneric,attr_element_count);
                  end;
              end;
            else
              consume(_ID); { Give a ident expected message, like tp7 }
          end;
        until false;
      end;

    { reads a record declaration }
    function record_dec(const n:tidstring;recsym:tsym;genericdef:tstoreddef;genericlist:tfphashobjectlist):tdef;
      var
         olddef : tdef;

      procedure set_typesym;
        begin
          if not assigned(recsym) then
            exit;
          if ttypesym(recsym).typedef=current_structdef then
            exit;
          ttypesym(recsym).typedef:=current_structdef;
          current_structdef.typesym:=recsym;
        end;

      procedure reset_typesym;
        begin
          if not assigned(recsym) then
            exit;
          if ttypesym(recsym).typedef<>current_structdef then
            exit;
          ttypesym(recsym).typedef:=olddef;
          current_structdef.typesym:=nil;
        end;

      var
         old_current_structdef: tabstractrecorddef;
         old_current_genericdef,
         old_current_specializedef: tstoreddef;
         old_parse_generic: boolean;
         recst: trecordsymtable;
         hadgendummy : boolean;
         alignment: Integer;
         dummyattrelcount : Integer;
         pushed_default_type : boolean;
         srsym : tsym;
         srsymtable : TSymtable;
         pre_body_size, pre_body_bitsize : longint;
         pre_body_align, pre_body_bitalign : shortint;
         pre_body_sorg : TIDString;
      begin
         begin_struct_decl;
         old_current_structdef:=current_structdef;
         old_current_genericdef:=current_genericdef;
         old_current_specializedef:=current_specializedef;
         old_parse_generic:=parse_generic;

         current_genericdef:=nil;
         current_specializedef:=nil;
         { create recdef }
         if (n<>'') or
            not(target_info.system in systems_jvm) then
           begin
             recst:=trecordsymtable.create(n,current_settings.packrecords,current_settings.alignment.recordalignmin);
             { can't use recst.realname^ instead of n, because recst.realname is
               nil in case of an empty name }
             current_structdef:=crecorddef.create(n,recst);
           end
         else
           begin
             { for the JVM target records always need a name, because they are
               represented by a class }
             recst:=trecordsymtable.create(current_module.realmodulename^+'__fpc_intern_recname_'+tostr(current_module.deflist.count),
               current_settings.packrecords,current_settings.alignment.recordalignmin);
             current_structdef:=crecorddef.create(recst.name^,recst);
           end;
         result:=current_structdef;
         { insert in symtablestack; wrap the body in try-finally. the finally
           uses remove() not pop(): a Fatal syntax error in the body can leave
           an inner parser's symtable on top (e.g. `f: function;` leaks the
           procvar parast), so pop(recst) would trip internalerror(200601232) }
         symtablestack.push(recst);
         try

         { usage of specialized type inside its generic template }
         if assigned(genericdef) then
           current_specializedef:=current_structdef
         { reject declaration of generic class inside generic class }
         else if assigned(genericlist) then
           current_genericdef:=current_structdef;

         { nested types of specializations are specializations as well }
         if assigned(old_current_structdef) and
             (df_specialization in old_current_structdef.defoptions) then
           include(current_structdef.defoptions,df_specialization);
         if assigned(old_current_structdef) and
             (df_generic in old_current_structdef.defoptions) then
           include(current_structdef.defoptions,df_generic);

         insert_generic_parameter_types(current_structdef,genericdef,genericlist,false);
         { when we are parsing a generic already then this is a generic as
           well }
         if old_parse_generic then
           include(current_structdef.defoptions, df_generic);
         parse_generic:=(df_generic in current_structdef.defoptions);
         if parse_generic and not assigned(current_genericdef) then
           current_genericdef:=current_structdef;
         { in non-Delphi modes we need a strict private symbol without type
           count and type parameters in the name to simply resolving }
         maybe_insert_generic_rename_symbol(n,genericlist);
         { apply $RTTI directive to current object }
         current_structdef.apply_rtti_directive(current_module.rtti_directive);

         { the correct typesym<->def relationship is needed for example when
           parsing parameters that are specializations of the record, when
           using nested constants and such or when specializing the type
           itself as a pointer type }
         if assigned(recsym) then
           olddef:=ttypesym(recsym).typedef
         else
           olddef:=nil;
         set_typesym;

         { composablerecords: `bitpacked record of T` modifier establishes
           DEFAULT_TYPE for the C-style `name: N` / `pad N` bitfield syntax
           inside the body. parse + push here before dispatching to
           parse_record_members / read_record_fields. plain `record of T`
           is rejected (no place for the default type to apply). }
         pushed_default_type:=false;
         pre_body_size:=-1;
         pre_body_bitsize:=-1;
         pre_body_align:=0;
         pre_body_bitalign:=0;
         if (m_composable_records in current_settings.modeswitches) and
            (current_scanner.token=_OF) then
           begin
             if recst.usefieldalignment<>bit_alignment then
               begin
                 Message(parser_e_record_of_requires_bitpacked);
                 consume(_OF);
                 if current_scanner.token=_ID then
                   consume(_ID);
               end
             else
               begin
                 consume(_OF);
                 if current_scanner.token=_ID then
                   begin
                     searchsym_type(current_scanner.pattern,srsym,srsymtable);
                     if assigned(srsym) and (srsym.typ=typesym) then
                       begin
                         push_composable_default_type(ttypesym(srsym).typedef);
                         pushed_default_type:=true;
                         consume(_ID);
                       end
                     else
                       begin
                         Message1(sym_e_id_no_member,current_scanner.orgpattern);
                         consume(_ID);
                       end;
                   end
                 else
                   consume(_ID);
               end;
           end;

         { composablerecords: pre-body modifiers - strict ordering, each
           modifier at most once. `size` XOR `bitsize` mutex,
           `align` XOR `bitalign` mutex. `bitalign` only meaningful in
           a bit-aligned record (`bitpacked record`). }
         if m_composable_records in current_settings.modeswitches then
           begin
             dummyattrelcount:=0; { bit 0=size, 1=bitsize, 2=align, 3=bitalign }
             while (current_scanner.token=_ID) and
                   ((current_scanner.pattern='SIZE') or
                    (current_scanner.pattern='BITSIZE') or
                    (current_scanner.pattern='ALIGN') or
                    (current_scanner.pattern='BITALIGN')) do
               begin
                 { the id might be a field name (e.g. `record size: integer; end;`)
                   instead of a modifier. save it, consume, then peek the next
                   token - if it's `:` / `,` / `;`, hand the name off to
                   read_record_fields as a pre-consumed first field and bail
                   out of the modifier loop (without firing the mutex / dup
                   checks - those apply to actual modifiers, not field names). }
                 pre_body_sorg:=current_scanner.orgpattern;
                 if current_scanner.pattern='SIZE' then
                   begin
                     consume(_ID);
                     if current_scanner.token in [_COLON,_COMMA,_SEMICOLON] then
                       begin
                         composable_pre_consumed_field_name:=pre_body_sorg;
                         break;
                       end;
                     if (dummyattrelcount and 1)<>0 then
                       Message1(parser_e_duplicate_modifier,'size');
                     if (dummyattrelcount and 2)<>0 then
                       Message(parser_e_size_bitsize_exclusive);
                     dummyattrelcount:=dummyattrelcount or 1;
                     pre_body_size:=get_intconst.svalue;
                     if pre_body_size<1 then
                       begin
                         Message(parser_e_illegal_expression);
                         pre_body_size:=-1;
                       end;
                   end
                 else if current_scanner.pattern='BITSIZE' then
                   begin
                     consume(_ID);
                     if current_scanner.token in [_COLON,_COMMA,_SEMICOLON] then
                       begin
                         composable_pre_consumed_field_name:=pre_body_sorg;
                         break;
                       end;
                     if (dummyattrelcount and 2)<>0 then
                       Message1(parser_e_duplicate_modifier,'bitsize');
                     if (dummyattrelcount and 1)<>0 then
                       Message(parser_e_size_bitsize_exclusive);
                     dummyattrelcount:=dummyattrelcount or 2;
                     pre_body_bitsize:=get_intconst.svalue;
                     if pre_body_bitsize<1 then
                       begin
                         Message(parser_e_illegal_expression);
                         pre_body_bitsize:=-1;
                       end;
                   end
                 else if current_scanner.pattern='ALIGN' then
                   begin
                     consume(_ID);
                     if current_scanner.token in [_COLON,_COMMA,_SEMICOLON] then
                       begin
                         composable_pre_consumed_field_name:=pre_body_sorg;
                         break;
                       end;
                     if (dummyattrelcount and 4)<>0 then
                       Message1(parser_e_duplicate_modifier,'align');
                     if (dummyattrelcount and 8)<>0 then
                       Message(parser_e_align_bitalign_exclusive);
                     dummyattrelcount:=dummyattrelcount or 4;
                     pre_body_align:=get_intconst.svalue;
                     if (pre_body_align<1) or
                        ((pre_body_align and (pre_body_align-1))<>0) then
                       begin
                         Message(parser_e_illegal_expression);
                         pre_body_align:=0;
                       end;
                   end
                 else { BITALIGN }
                   begin
                     consume(_ID);
                     if current_scanner.token in [_COLON,_COMMA,_SEMICOLON] then
                       begin
                         composable_pre_consumed_field_name:=pre_body_sorg;
                         break;
                       end;
                     if (dummyattrelcount and 8)<>0 then
                       Message1(parser_e_duplicate_modifier,'bitalign');
                     if (dummyattrelcount and 4)<>0 then
                       Message(parser_e_align_bitalign_exclusive);
                     dummyattrelcount:=dummyattrelcount or 8;
                     pre_body_bitalign:=get_intconst.svalue;
                     if pre_body_bitalign<1 then
                       begin
                         Message(parser_e_illegal_expression);
                         pre_body_bitalign:=0;
                       end;
                   end;
               end;
             if current_scanner.token=_OF then
               begin
                 Message(parser_e_of_must_be_first);
                 consume(_OF);
                 if current_scanner.token=_ID then
                   consume(_ID);
               end;
           end;

         { forgiving syntax: accept an optional `;` between pre-body
           modifiers and the body, matching the natural reading flow of
           `record of T bitsize N;` `  fields...` }
         while (m_composable_records in current_settings.modeswitches) and
               (current_scanner.token=_SEMICOLON) do
           consume(_SEMICOLON);

         try

         if m_advanced_records in current_settings.modeswitches then
           begin
             parse_record_members(recsym);
           end
         else
           begin
             read_record_fields([vd_record],nil,nil,hadgendummy,dummyattrelcount);
{$ifdef jvm}
             { we need a constructor to create temps, a deep copy helper, ... }
             add_java_default_record_methods_intf(trecorddef(current_structdef));
{$endif}
             if target_info.system in systems_typed_constants_node_init then
               add_typedconst_init_routine(current_structdef);
             consume(_END);
            end;

         finally
           if pushed_default_type then
             pop_composable_default_type;
         end;

         reset_typesym;

         if (current_scanner.token=_ID) and (current_scanner.pattern='ALIGN') then
           begin
             consume(_ID);
             alignment:=get_intconst.svalue;
             { "(alignment and not $7F) = 0" means it's between 0 and 127, and
               PopCnt = 1 for powers of 2 }
             if ((alignment and not $7F) <> 0) or (PopCnt(Byte(alignment))<>1) then
               message(scanner_e_illegal_alignment_directive)
             else
               begin
                 recst.recordalignment:=shortint(alignment);
                 recst.explicitrecordalignment:=shortint(alignment);
               end;
           end;
         { composablerecords: apply pre-body modifiers parsed before the
           record body. bitsize is bit-precise (peeks the in-construction
           databitsize); size is byte-precise. align bumps record alignment. }
         if pre_body_bitsize>=0 then
           begin
             if recst.current_bit_offset>pre_body_bitsize then
               Message2(parser_e_record_exceeds_bitsize,
                        tostr(recst.current_bit_offset),tostr(pre_body_bitsize));
             recst.datasize:=(pre_body_bitsize+7) div 8;
           end;
         if pre_body_size>=0 then
           begin
             if recst.datasize>pre_body_size then
               Message2(parser_e_record_exceeds_size,
                        tostr(recst.datasize),tostr(pre_body_size));
             recst.datasize:=pre_body_size;
           end;
         if pre_body_align>0 then
           begin
             if pre_body_align>recst.recordalignment then
               recst.recordalignment:=pre_body_align;
             if pre_body_align>recst.explicitrecordalignment then
               recst.explicitrecordalignment:=pre_body_align;
           end;
         { `bitalign N` only meaningful in bit-aligned record; convert
           to byte alignment by ceil(N/8) for the record-level alignment }
         if pre_body_bitalign>0 then
           begin
             alignment:=(pre_body_bitalign+7) div 8;
             if alignment>recst.recordalignment then
               recst.recordalignment:=alignment;
             if alignment>recst.explicitrecordalignment then
               recst.explicitrecordalignment:=alignment;
           end;
         { make the record size aligned (has to be done before inserting the
           parameters, because that may depend on the record's size) }
         recst.addalignmentpadding;
         { don't keep track of procdefs in a separate list, because the
           compiler may add additional procdefs (e.g. property wrappers for
           the jvm backend) }
         insert_struct_hidden_paras(trecorddef(current_structdef));
         { restore symtable stack }
         finally
           symtablestack.remove(recst);
         end;
         if trecorddef(current_structdef).is_packed and is_managed_type(current_structdef) then
           Message(type_e_no_packed_inittable);
         { restore old state }
         parse_generic:=old_parse_generic;
         current_structdef:=old_current_structdef;
         current_genericdef:=old_current_genericdef;
         current_specializedef:=old_current_specializedef;
         { tuples parsed inside this definition got their layout from the
           then-incomplete record size - redo it now that the size is final }
         end_struct_decl;
      end;


    { reads a type definition and returns a pointer to it }
    procedure read_named_type(var def:tdef;const newsym:tsym;genericdef:tstoreddef;genericlist:tfphashobjectlist;parseprocvardir:boolean;var hadtypetoken:boolean);
      const
        SingleTypeOptionsInTypeBlock:array[Boolean] of TSingleTypeOptions = ([],[stoIsForwardDef]);
      var
        pt : tnode;
        tt2 : tdef;
        aktenumdef : tenumdef;
        s : TIDString;
        l,v : TConstExprInt;
        oldpackrecords : longint;
        defpos,storepos : tfileposinfo;
        name: TIDString;
        { composablerecords: `(kA, kB, kC) of T` anonymous-enum storage type }
        storage_def : tdef;
        storage_lo, storage_hi : tconstexprint;

        procedure expr_type;
        var
           pt1,pt2 : tnode;
           lv,hv   : TConstExprInt;
           old_block_type : tblock_type;
           dospecialize : boolean;
           newdef  : tdef;
           sym     : tsym;
           genstr  : string;
           gencount : longint;
        begin
           old_block_type:=block_type;
           dospecialize:=false;
           { use of current parsed object:
             classes, objects, records can be used also in themself }
           if (current_scanner.token=_ID) then
             if try_parse_structdef_nested_type(def,current_structdef,false) then
               exit;
           { we can't accept a equal in type }
           pt1:=comp_expr([ef_type_only]);
           if try_to_consume(_POINTPOINT) then
             begin
               { get high value of range }
               pt2:=comp_expr([]);
               { make both the same type or give an error. This is not
                 done when both are integer values, because typecasting
                 between -3200..3200 will result in a signed-unsigned
                 conflict and give a range check error (PFV) }
               if not(is_integer(pt1.resultdef) and is_integer(pt2.resultdef)) then
                 inserttypeconv(pt1,pt2.resultdef);
               { both must be evaluated to constants now }
               if (pt1.nodetype=ordconstn) and
                  (pt2.nodetype=ordconstn) then
                 begin
                   lv:=tordconstnode(pt1).value;
                   hv:=tordconstnode(pt2).value;
                   { Check bounds }
                   if hv<lv then
                     message(parser_e_upper_lower_than_lower)
                   else if (lv.signed and (lv.svalue<0)) and (not hv.signed and (hv.uvalue>qword(high(int64)))) then
                     message(type_e_cant_eval_constant_expr)
                   else
                     begin
                       { All checks passed, create the new def }
                       case pt1.resultdef.typ of
                         enumdef :
                           def:=cenumdef.create_subrange(tenumdef(pt1.resultdef),lv.svalue,hv.svalue);
                         orddef :
                           begin
                             if is_char(pt1.resultdef) then
                               def:=corddef.create(uchar,lv,hv,true)
                             else
                               if is_boolean(pt1.resultdef) then
                                 def:=corddef.create(pasbool1,lv,hv,true)
                               else if is_signed(pt1.resultdef) then
                                 def:=corddef.create(range_to_basetype(lv,hv),lv,hv,true)
                               else
                                 def:=corddef.create(range_to_basetype(lv,hv),lv,hv,true);
                           end;
                         else
                           internalerror(2019050527);
                       end;
                     end;
                 end
               else
                 Message(sym_e_error_in_type_def);
               pt2.free;
               pt2 := nil;
             end
           else
             begin
               { a simple type renaming or generic specialization }
               if (pt1.nodetype=typen) then
                 begin
                   def:=ttypenode(pt1).resultdef;
                   { Delphi mode specialization? }
                   if (m_implicit_generics in current_settings.modeswitches) then
                     dospecialize:=current_scanner.token=_LSHARPBRACKET
                   else
                     begin
                       dospecialize:=false;
                       { in non-Delphi modes we might get a inline specialization
                         without "specialize" or "<T>" of the same type we're
                         currently parsing, so we need to handle that special }
                       newdef:=nil;
                     end;
                   if not dospecialize and
                       assigned(ttypenode(pt1).typesym) and
                       (ttypenode(pt1).typesym.typ=typesym) and
                       (sp_generic_dummy in ttypenode(pt1).typesym.symoptions) and
                       assigned(current_structdef) and
                       (
                         (
                           not (m_implicit_generics in current_settings.modeswitches) and
                           (ttypesym(ttypenode(pt1).typesym).typedef.typ=undefineddef) and
                           (df_generic in current_structdef.defoptions) and
                           (ttypesym(ttypenode(pt1).typesym).typedef.owner=current_structdef.owner) and
                           (upper(ttypenode(pt1).typesym.realname)=copy(current_structdef.objname^,1,pos('$',current_structdef.objname^)-1))
                         ) or (
                           { this could be a nested specialization which uses
                             the type name of a surrounding generic to
                             reference the specialization of said surrounding
                             class }
                           (df_specialization in current_structdef.defoptions) and
                           return_specialization_of_generic(current_structdef,ttypesym(ttypenode(pt1).typesym).typedef,newdef)
                         )
                       )
                       then
                     begin
                       if assigned(newdef) then
                         def:=newdef
                       else
                         def:=current_structdef;
                       if assigned(def) then
                         { handle nested types }
                         post_comp_expr_gendef(def)
                       else
                         def:=generrordef;
                     end;
                   if dospecialize then
                     begin
                       if not assigned(ttypenode(pt1).typesym) then
                         internalerror(2025103102);
                       generate_specialization(def,false,false,name,ttypenode(pt1).typesym.name,ttypenode(pt1).typesym.owner);
                       { handle nested types }
                       if assigned(def) then
                         post_comp_expr_gendef(def);
                     end
                   else
                     begin
                       if assigned(current_specializedef) and (def=current_specializedef.genericdef) then
                         begin
                           def:=current_specializedef
                         end
                       else if (def=current_genericdef) then
                         begin
                           def:=current_genericdef
                         end
                       else if tstoreddef(def).is_generic and
                           { TODO : check once nested generics are allowed }
                           not
                             (
                               parse_generic and
                               (current_genericdef.typ in [recorddef,objectdef]) and
                               (def.typ in [recorddef,objectdef]) and
                               (
                                 { if both defs belong to the same generic (e.g. both are
                                   subtypes) then we must allow the usage }
                                 defs_belong_to_same_generic(def,current_genericdef) or
                                 { this is needed to correctly resolve "type Foo=SomeGeneric<T>"
                                   declarations inside a generic }
                                 (
                                   (ttypenode(pt1).typesym<>nil) and
                                   sym_is_owned_by(ttypenode(pt1).typesym,tabstractrecorddef(current_genericdef).symtable)
                                 )
                               )
                             )
                           then
                         begin
                           if assigned(def.typesym) then
                             begin
                               if ttypesym(def.typesym).typedef.typ<>undefineddef then
                                 { non-Delphi modes... }
                                 split_generic_name(def.typesym.name,genstr,gencount)
                               else
                                 genstr:=def.typesym.name;
                               sym:=resolve_generic_dummysym(genstr);
                             end
                           else
                             sym:=nil;
                           if assigned(sym) and
                               not (sp_generic_dummy in sym.symoptions) and
                               (sym.typ=typesym) then
                             def:=ttypesym(sym).typedef
                           else
                             begin
                               Message(parser_e_no_generics_as_types);
                               def:=generrordef;
                             end;
                         end
                       else if is_classhelper(def) then
                         begin
                           Message(parser_e_no_category_as_types);
                           def:=generrordef
                         end
                     end;
                 end
               else
                 Message(sym_e_error_in_type_def);
             end;
           pt1.free;
           pt1 := nil;
           block_type:=old_block_type;
        end;


      procedure set_dec;
        begin
          consume(_SET);
          consume(_OF);
          read_anon_type(tt2,true,nil);
          if assigned(tt2) then
           begin
             case tt2.typ of
               { don't forget that min can be negativ  PM }
               enumdef :
                 if (tenumdef(tt2).min>=0) and
                    (tenumdef(tt2).max<=255) then
                  // !! def:=csetdef.create(tt2,tenumdef(tt2.def).min,tenumdef(tt2.def).max),true)
                  def:=csetdef.create(tt2,tenumdef(tt2).min,tenumdef(tt2).max,true)
                 else
                  Message(sym_e_ill_type_decl_set);
               orddef :
                 begin
                   if (torddef(tt2).ordtype=uwidechar) then
                     begin
                     if (m_default_unicodestring in current_settings.modeswitches) then
                       begin
                         Message(parser_w_widechar_set_reduced);
                         def:=csetdef.create(cansichartype,torddef(cansichartype).low.svalue,torddef(cansichartype).high.svalue,true);
                       end
                     else
                       Message(sym_e_ill_type_decl_set);
                     end
                   else if (torddef(tt2).ordtype<>uvoid) and
                      (torddef(tt2).low>=0) then
                     // !! def:=csetdef.create(tt2,torddef(tt2.def).low,torddef(tt2.def).high),true)
                     if Torddef(tt2).high>int64(high(byte)) then
                       message(sym_e_ill_type_decl_set)
                     else
                       def:=csetdef.create(tt2,torddef(tt2).low.svalue,torddef(tt2).high.svalue,true)
                   else
                     Message(sym_e_ill_type_decl_set);
                 end;
               { generic parameter? }
               undefineddef:
                ;
               else
                 Message(sym_e_ill_type_decl_set);
             end;
           end
          else
           def:=generrordef;
        end;


      procedure pointer_dec;
        var
          sym: tsym;
        begin
          consume(_CARET);
          single_type(tt2,
              SingleTypeOptionsInTypeBlock[block_type=bt_type]+[stoAllowSpecialization]
            );
          { in case of e.g. var or const sections we need to especially
            check that we don't use a generic dummy symbol }
          if (block_type<>bt_type) and
              (tt2.typ=undefineddef) and
              assigned(tt2.typesym) and
              (sp_generic_dummy in tt2.typesym.symoptions) then
            begin
              sym:=resolve_generic_dummysym(tt2.typesym.name);
              if assigned(sym) and
                  not (sp_generic_dummy in sym.symoptions) and
                  (sym.typ=typesym) then
                tt2:=ttypesym(sym).typedef
              else
                Message(parser_e_no_generics_as_types);
            end;
          { don't use cpointerdef.getreusable() here, since this is a type
            declaration (-> must create new typedef) }
          def:=cpointerdef.create(tt2);
          if tt2.typ=forwarddef then
            current_module.checkforwarddefs.add(def);
        end;


      procedure array_dec(is_packed:boolean;genericdef:tstoreddef;genericlist:tfphashobjectlist);
        var
          isgeneric : boolean;
          lowval,
          highval   : TConstExprInt;
          indexdef  : tdef;
          hdef      : tdef;
          arrdef    : tarraydef;

        procedure setdefdecl(def:tdef);
          begin
            case def.typ of
              enumdef :
                begin
                  lowval:=tenumdef(def).min;
                  highval:=tenumdef(def).max;
                  if (m_fpc in current_settings.modeswitches) and
                     (tenumdef(def).has_jumps) then
                   Message(type_e_array_index_enums_with_assign_not_possible);
                  indexdef:=def;
                end;
              orddef :
                begin
                  if torddef(def).ordtype in [uchar,
                    u8bit,
                    s8bit,s16bit,
{$if defined(cpu32bitaddr) or defined(cpu64bitaddr)}
                    u16bit,s32bit,
{$endif defined(cpu32bitaddr) or defined(cpu64bitaddr)}
{$ifdef cpu64bitaddr}
                    u32bit,s64bit,
{$endif cpu64bitaddr}
                    pasbool1,pasbool8,pasbool16,pasbool32,pasbool64,
                    bool8bit,bool16bit,bool32bit,bool64bit,
                    uwidechar] then
                    begin
                       lowval:=torddef(def).low;
                       highval:=torddef(def).high;
                       indexdef:=def;
                    end
                  else
                    Message1(parser_e_type_cant_be_used_in_array_index,def.typename);
                end;
              { generic parameter? }
              undefineddef:
                begin
                  lowval:=0;
                  highval:=1;
                  indexdef:=def;
                  isgeneric:=true;
                end;
              else
                Message(sym_e_error_in_type_def);
            end;
          end;

        var
          old_current_genericdef,
          old_current_specializedef: tstoreddef;
          first,
          old_parse_generic: boolean;
        begin
           old_current_genericdef:=current_genericdef;
           old_current_specializedef:=current_specializedef;
           old_parse_generic:=parse_generic;

           current_genericdef:=nil;
           current_specializedef:=nil;
           first:=true;
           arrdef:=carraydef.create(0,0,s32inttype);
           consume(_ARRAY);

           { usage of specialized type inside its generic template }
           if assigned(genericdef) then
             current_specializedef:=arrdef
           { reject declaration of generic class inside generic class }
           else if assigned(genericlist) then
             current_genericdef:=arrdef;
           symtablestack.push(arrdef.symtable);
           insert_generic_parameter_types(arrdef,genericdef,genericlist,false);
           { there are two possibilities for the following to be true:
             * the array declaration itself is generic
             * the array is declared inside a generic
             in both cases we need "parse_generic" and "current_genericdef"
             so that e.g. specializations of another generic inside the
             current generic can be used (either inline ones or "type" ones) }
           if old_parse_generic then
             include(arrdef.defoptions,df_generic);
           parse_generic:=(df_generic in arrdef.defoptions);
           if parse_generic and not assigned(current_genericdef) then
             current_genericdef:=old_current_genericdef;

           { open array? }
           if try_to_consume(_LECKKLAMMER) then
             begin
                { flexible array member: `array[] of T` shares the
                  high < low shape with a dynamic-array def but carries a
                  separate flag so the FAM-only restrictions can fire }
                if (m_flexible_arrays in current_settings.modeswitches) and
                   (current_scanner.token=_RECKKLAMMER) then
                  begin
                    consume(_RECKKLAMMER);
                    if is_packed then
                      Message(parser_e_packed_dynamic_open_array);
                    arrdef.lowrange:=0;
                    arrdef.highrange:=-1;
                    arrdef.rangedef:=sizesinttype;
                    include(arrdef.arrayoptions,ado_IsFlexibleArray);
                    def:=arrdef;
                  end
                else
                  begin
                { defaults }
                indexdef:=generrordef;
                isgeneric:=false;
                { use defaults which don't overflow the compiler }
                lowval:=0;
                highval:=0;
                repeat
                  { read the expression and check it, check apart if the
                    declaration is an enum declaration because that needs to
                    be parsed by readtype (PFV) }
                  if current_scanner.token=_LKLAMMER then
                   begin
                     read_anon_type(hdef,true,nil);
                     setdefdecl(hdef);
                   end
                  else
                   begin
                     pt:=expr(true);
                     isgeneric:=false;
                     if pt.nodetype=typen then
                       setdefdecl(pt.resultdef)
                     else
                       begin
                         if pt.nodetype=rangen then
                           begin
                             if nf_generic_para in pt.flags then
                               isgeneric:=true;
                             { pure ordconstn expressions can be checked for
                               generics as well, but don't give an error in case
                               of parsing a generic if that isn't yet the case }
                             if (trangenode(pt).left.nodetype=ordconstn) and
                                (trangenode(pt).right.nodetype=ordconstn) then
                               begin
                                 { make both the same type or give an error. This is not
                                   done when both are integer values, because typecasting
                                   between -3200..3200 will result in a signed-unsigned
                                   conflict and give a range check error (PFV) }
                                 if not(is_integer(trangenode(pt).left.resultdef) and is_integer(trangenode(pt).left.resultdef)) then
                                   inserttypeconv(trangenode(pt).left,trangenode(pt).right.resultdef);
                                 lowval:=tordconstnode(trangenode(pt).left).value;
                                 highval:=tordconstnode(trangenode(pt).right).value;
                                 if highval<lowval then
                                  begin
                                    { ignore error if node is generic param }
                                    if not (nf_generic_para in pt.flags) then
                                      Message(parser_e_array_lower_less_than_upper_bound);
                                    highval:=lowval;
                                  end
                                 else if (lowval<int64(low(asizeint))) or
                                         (highval>high(asizeint)) then
                                   begin
                                     Message(parser_e_array_range_out_of_bounds);
                                     lowval :=0;
                                     highval:=0;
                                   end;
                                 if is_integer(trangenode(pt).left.resultdef) then
                                   range_to_type(lowval,highval,indexdef)
                                 else
                                   indexdef:=trangenode(pt).left.resultdef;
                               end
                             else
                               if not parse_generic then
                                 Message(type_e_cant_eval_constant_expr)
                               else
                                 { we need a valid range for debug information }
                                 range_to_type(lowval,highval,indexdef);
                           end
                         else if (m_unleashed in current_settings.modeswitches) and
                                 (pt.nodetype=ordconstn) and
                                 is_integer(pt.resultdef) then
                           begin
                             { array[N] is shorthand for array[0..N-1] }
                             highval:=tordconstnode(pt).value;
                             if highval<1 then
                               begin
                                 { a generic const parameter has no concrete value
                                   yet; skip the error and let specialization build
                                   the real range }
                                 if not (nf_generic_para in pt.flags) then
                                   Message(parser_e_array_lower_less_than_upper_bound);
                                 highval:=1;
                               end;
                             lowval:=0;
                             highval:=highval-1;
                             if (lowval<int64(low(asizeint))) or
                                (highval>high(asizeint)) then
                               begin
                                 Message(parser_e_array_range_out_of_bounds);
                                 lowval:=0;
                                 highval:=0;
                               end;
                             range_to_type(lowval,highval,indexdef);
                           end
                         else
                           Message(sym_e_error_in_type_def)
                       end;
                     pt.free;
                     pt := nil;
                   end;

                  { if we are not at the first dimension, add the new array
                    as element of the existing array, otherwise modify the existing array }
                  if not(first) then
                    begin
                      arrdef.elementdef:=carraydef.create(lowval.svalue,highval.svalue,indexdef);
                      { push new symtable }
                      symtablestack.pop(arrdef.symtable);
                      arrdef:=tarraydef(arrdef.elementdef);
                      symtablestack.push(arrdef.symtable);
                      { correctly update the generic information of the new array def }
                      insert_generic_parameter_types(arrdef,genericdef,genericlist,false);
                      if old_parse_generic then
                        include(arrdef.defoptions,df_generic);
                    end
                  else
                    begin
                      arrdef.lowrange:=lowval.svalue;
                      arrdef.highrange:=highval.svalue;
                      arrdef.rangedef:=indexdef;
                      def:=arrdef;
                      first:=false;
                    end;
                  if is_packed then
                    include(arrdef.arrayoptions,ado_IsBitPacked);
                  if isgeneric then
                    include(arrdef.arrayoptions,ado_IsGeneric);

                  if current_scanner.token=_COMMA then
                    consume(_COMMA)
                  else
                    break;
                until false;
                consume(_RECKKLAMMER);
                  end;
             end
           else
             begin
                if is_packed then
                  Message(parser_e_packed_dynamic_open_array);
                arrdef.lowrange:=0;
                arrdef.highrange:=-1;
                arrdef.rangedef:=sizesinttype;
                include(arrdef.arrayoptions,ado_IsDynamicArray);
                def:=arrdef;
             end;
           consume(_OF);
           read_anon_type(tt2,true,nil);
           { per-element size would be undefined for an array of FAM-record,
             and a bare flexible array cannot be an element either }
           if is_flexible_array(tt2) then
             begin
               Message(parser_e_fam_outside_record);
               tt2:=generrordef;
             end
           else if record_has_flexible_array_field(tt2) then
             begin
               Message1(parser_e_fam_record_in_array,tt2.typename);
               tt2:=generrordef;
             end;
           { set element type of the last array definition }
           if assigned(arrdef) then
             begin
               symtablestack.pop(arrdef.symtable);
               { a function reference without a type declaration is
                 converted to its interface here }
               if (tt2.typ=procvardef) and
                  (po_is_function_ref in tprocvardef(tt2).procoptions) and
                  not assigned(tt2.typesym) then
                 begin
                   if not (m_function_references in current_settings.modeswitches) and
                       not (po_is_block in tprocvardef(tt2).procoptions) then
                     Message(sym_e_error_in_type_def)
                   else
                     begin
                       { inside a specialization the interface pairs with
                         the one of the generic array }
                       if assigned(genericdef) and (genericdef.typ=arraydef) then
                         begin
                           hdef:=genericdef;
                           while tarraydef(hdef).elementdef.typ=arraydef do
                             hdef:=tarraydef(hdef).elementdef;
                           if is_funcref(tarraydef(hdef).elementdef) then
                             tstoreddef(tt2).genericdef:=tstoreddef(tarraydef(hdef).elementdef);
                         end;
                       adjust_funcref(tt2,nil,nil);
                       if current_scanner.replay_stack_depth=0 then
                         tt2.register_def;
                     end;
                 end;
               arrdef.elementdef:=tt2;
               if is_packed and
                  is_managed_type(tt2) then
                 Message(type_e_no_packed_inittable);
             end;
           { restore old state }
           parse_generic:=old_parse_generic;
           current_genericdef:=old_current_genericdef;
           current_specializedef:=old_current_specializedef;
        end;


        function procvar_dec(genericdef:tstoreddef;genericlist:tfphashobjectlist;sym:tsym;doregister:boolean):tdef;
          var
            is_func:boolean;
            pd:tprocvardef;
            old_current_genericdef,
            old_current_specializedef: tstoreddef;
            old_parse_generic: boolean;
            olddef : tdef;
          begin
            old_current_genericdef:=current_genericdef;
            old_current_specializedef:=current_specializedef;
            old_parse_generic:=parse_generic;

            current_genericdef:=nil;
            current_specializedef:=nil;
            olddef:=nil;

            is_func:=(current_scanner.token=_FUNCTION);
            if current_scanner.token in [_FUNCTION,_PROCEDURE] then
              consume(current_scanner.token)
            else
              consume(_FUNCTION);
            pd:=cprocvardef.create(normal_function_level,doregister);

            if assigned(sym) then
              begin
                pd.typesym:=sym;
                olddef:=ttypesym(sym).typedef;
                ttypesym(sym).typedef:=pd;
              end;

            { usage of specialized type inside its generic template }
            if assigned(genericdef) then
              current_specializedef:=pd
            { reject declaration of generic class inside generic class }
            else if assigned(genericlist) then
              current_genericdef:=pd;
            symtablestack.push(pd.parast);
            insert_generic_parameter_types(pd,genericdef,genericlist,false);
            { there are two possibilities for the following to be true:
              * the procvar declaration itself is generic
              * the procvar is declared inside a generic
              in both cases we need "parse_generic" and "current_genericdef"
              so that e.g. specializations of another generic inside the
              current generic can be used (either inline ones or "type" ones) }
            if old_parse_generic then
              include(pd.defoptions,df_generic);
            parse_generic:=(df_generic in pd.defoptions);
            if parse_generic and not assigned(current_genericdef) then
              current_genericdef:=old_current_genericdef;

            if current_scanner.token=_LKLAMMER then
              parse_parameter_dec(pd);
            if is_func then
              begin
                consume(_COLON);
                pd.proctypeoption:=potype_function;
                pd.returndef:=result_type([stoAllowSpecialization]);
                { a FAM-record cannot be returned by value through a
                  procedural type either }
                if record_has_flexible_array_field(pd.returndef) then
                  begin
                    Message1(parser_e_fam_record_on_stack,pd.returndef.typename);
                    pd.returndef:=generrordef;
                  end;
              end
            else
              pd.proctypeoption:=potype_procedure;
            if try_to_consume(_OF) then
              begin
                consume(_OBJECT);
                include(pd.procoptions,po_methodpointer);
              end
            else if (m_nested_procvars in current_settings.modeswitches) and
                    try_to_consume(_IS) then
              begin
                consume(_NESTED);
                pd.parast.symtablelevel:=normal_function_level+1;
                pd.check_mark_as_nested;
              end;
            symtablestack.pop(pd.parast);
            { possible proc directives }
            if parseprocvardir then
              begin
                if check_proc_directive(true) then
                  parse_proctype_directives(pd);
                { Add implicit hidden parameters and function result }
                handle_calling_convention(pd,hcc_default_actions_intf);
              end;
            { restore old state }
            parse_generic:=old_parse_generic;
            current_genericdef:=old_current_genericdef;
            current_specializedef:=old_current_specializedef;

            if assigned(sym) then
              begin
                pd.typesym:=nil;
                ttypesym(sym).typedef:=olddef;
              end;

            result:=pd;
          end;

      var
        p  : tnode;
        hdef : tdef;
        enumdupmsg, first, is_specialize : boolean;
        oldlocalswitches : tlocalswitches;
        bitpacking: boolean;
        stitem: psymtablestackitem;
        sym: tsym;
        st: tsymtable;
      begin
         def:=nil;
         v:=0;
         l:=0;
         if assigned(newsym) then
           name:=newsym.RealName
         else
           name:='';
         { unleashed: Type(expr) intrinsic in named-type position. three cases:
             - hadtypetoken=false, token=_TYPE: regular type-position like
               `var y: Type(x)`, `array of Type(x)`, `^Type(x)`. consume the
               type keyword ourselves.
             - hadtypetoken=true, token=_LKLAMMER: caller (a type-block strong-
               alias parser) already ate `Type` thinking it was the strong-alias
               keyword. reset hadtypetoken so the strong-alias copy is skipped.
             - hadtypetoken=true, token=_TYPE: form `= type Type(expr)`, where
               the first `type` was the strong-alias marker and the second is
               the intrinsic. keep hadtypetoken=true so the strong-alias copy
               is applied to the resulting def. }
         if m_unleashed in current_settings.modeswitches then
           begin
             if hadtypetoken and (current_scanner.token=_LKLAMMER) then
               begin
                 hadtypetoken:=false;
                 def:=parse_type_intrinsic_body;
                 exit;
               end
             else if current_scanner.token=_TYPE then
               begin
                 consume(_TYPE);
                 if current_scanner.token=_LKLAMMER then
                   begin
                     def:=parse_type_intrinsic_body;
                     exit;
                   end;
                 { fall through; the consumed _TYPE was an error in this
                   position, recover via standard error path below }
               end;
           end;
         { type a = type ..,; syntax is allowed only with type syms and apparently helpers, see below }
         if hadtypetoken and
             (
               (current_scanner.token<>_ID) or
               (
                 (m_function_references in current_settings.modeswitches) and
                 (current_scanner.idtoken=_REFERENCE)
               )
             ) and
             (current_scanner.token<>_STRING) and (current_scanner.token<>_FILE) and
             { "t = type of <operand>" and "t = type type of <operand>" }
             not (
               (m_type_inquiry in current_settings.modeswitches) and
               (current_scanner.token in [_OF,_TYPE])
             ) then
           consume(_ID);
         { `future of T` / bare `future` in a named/var/type position; the
           element type (and result types) reach the analogous check in
           single_type }
         if (m_asyncawait in current_settings.modeswitches) and
            (current_scanner.token=_ID) and
            (current_scanner.pattern='FUTURE') then
           begin
             consume(_ID);
             if try_to_consume(_OF) then
               begin
                 single_type(tt2,[stoAllowTypeDef]);
                 def:=get_future_intf_def(tt2);
               end
             else
               def:=get_future_intf_def(nil);
             if def=nil then
               def:=generrordef;
             exit;
           end;
         case current_scanner.token of
            _STRING,_FILE:
              begin
                if hadtypetoken then
                  single_type(def,[])
                else
                  single_type(def,[stoAllowTypeDef]);
              end;
           _LKLAMMER:
              begin
                consume(_LKLAMMER);
                { try tuple parsing first when TUPLES modeswitch is on;
                  fall through to enum parsing if it turns out not to be one }
                if (not (m_tuples in current_settings.modeswitches)) or
                   (not try_consume_tuple_type(def,genericdef,genericlist)) then
                  begin
                first:=true;
                { allow negativ value_str }
                l:=int64(-1);
                enumdupmsg:=false;
                { check that we are not adding an enum from specialization
                  we can't just use current_specializedef because of inner types
                  like specialize array of record }
                is_specialize:=false;
                stitem:=symtablestack.stack;
                while assigned(stitem) do
                  begin
                    { check records, classes and arrays because they can be specialized }
                    if stitem^.symtable.symtabletype in [recordsymtable,ObjectSymtable,arraysymtable] then
                      begin
                        is_specialize:=is_specialize or (df_specialization in tstoreddef(stitem^.symtable.defowner).defoptions);
                        stitem:=stitem^.next;
                      end
                    else
                      break;
                  end;
                if not is_specialize then
                  aktenumdef:=cenumdef.create
                else
                  aktenumdef:=nil;
                repeat
                  { if it is a specialization then search the first enum member
                    and get the member owner instead of just created enumdef }
                  if not assigned(aktenumdef) then
                    begin
                      if not searchsym(current_scanner.pattern,sym,st) then
                        internalerror(202504121)
                      else if sym.typ=enumsym then
                        aktenumdef:=tenumsym(sym).definition
                      else
                        internalerror(201101021);
                    end;
                  s:=current_scanner.orgpattern;
                  defpos:=current_tokenpos;
                  consume(_ID);
                  { only allow assigning of specific numbers under fpc mode }
                  if not(m_tp7 in current_settings.modeswitches) and
                     (
                      { in fpc mode also allow := to be compatible
                        with previous 1.0.x versions }
                      ((m_fpc in current_settings.modeswitches) and
                       try_to_consume(_ASSIGNMENT)) or
                      try_to_consume(_EQ)
                     ) then
                    begin
                       oldlocalswitches:=current_settings.localswitches;
                       include(current_settings.localswitches,cs_allow_enum_calc);
                       p:=comp_expr([ef_accept_equal]);
                       current_settings.localswitches:=oldlocalswitches;
                       if (p.nodetype=ordconstn) then
                        begin
                          { we expect an integer or an enum of the
                            same type }
                          if is_integer(p.resultdef) or
                             is_char(p.resultdef) or
                             equal_defs(p.resultdef,aktenumdef) then
                           v:=tordconstnode(p).value
                          else
                           IncompatibleTypes(p.resultdef,s32inttype);
                        end
                       else
                        Message(parser_e_illegal_expression);
                       p.free;
                       p := nil;
                       { please leave that a note, allows type save }
                       { declarations in the win32 units ! }
                       if (not first) and (v<=l) and (not enumdupmsg) then
                        begin
                          Message(parser_n_duplicate_enum);
                          enumdupmsg:=true;
                        end;
                       l:=v;
                    end
                  else
                    l:=l+1;
                  first:=false;
                  { don't generate enum members if this is a specialization because aktenumdef is copied from the generic type }
                  if not is_specialize then
                    begin
                      storepos:=current_tokenpos;
                      current_tokenpos:=defpos;
                      if (l.svalue<low(longint)) or (l.svalue>high(longint)) then
                        if m_delphi in current_settings.modeswitches then
                          Message(parser_w_enumeration_out_of_range)
                        else
                          Message(parser_e_enumeration_out_of_range);
                      tenumsymtable(aktenumdef.symtable).insertsym(cenumsym.create(s,aktenumdef,longint(l.svalue)));
                      if not (cs_scopedenums in current_settings.localswitches) or
                          { also provide the global symbol for anonymous enums }
                          not assigned(newsym) then
                        tstoredsymtable(aktenumdef.owner).insertsym(cenumsym.create(s,aktenumdef,longint(l.svalue)));
                      current_tokenpos:=storepos;
                    end;
                until not try_to_consume(_COMMA);
                def:=aktenumdef;
                consume(_RKLAMMER);
                { composablerecords: optional `of T` storage type for the
                  anonymous enum. shrinks (or grows) the enum's savesize to
                  match T, after validating that every declared enum value
                  fits in T's ordinal range. analogue of `union of T` and
                  `bitpacked record of T`. }
                if (m_composable_records in current_settings.modeswitches) and
                   (current_scanner.token=_OF) then
                  begin
                    consume(_OF);
                    single_type(storage_def,[stoAllowSpecialization]);
                    if not is_ordinal(storage_def) then
                      Message1(parser_e_enum_storage_not_ordinal,storage_def.typename)
                    else
                      begin
                        getrange(storage_def,storage_lo,storage_hi);
                        if (aktenumdef.min<storage_lo) or
                           (aktenumdef.max>storage_hi) then
                          Message3(parser_e_enum_value_out_of_storage,
                                   tostr(aktenumdef.max),
                                   storage_def.typename,
                                   tostr(storage_hi))
                        else
                          aktenumdef.calcsavesize(storage_def.size);
                      end;
                  end;
{$ifdef jvm}
                jvm_maybe_create_enum_class(name,def);
{$endif}
                  end;
              end;
            _TYPE:
              begin
                { "type of <operand>" }
                if m_type_inquiry in current_settings.modeswitches then
                  def:=parse_type_inquiry(false)
                else
                  begin
                    message(type_e_type_id_expected);
                    def:=generrordef;
                  end;
              end;
            _OF:
              begin
                { "t = type of <operand>": the "type" token was already
                  consumed as the "unique type" token by the caller }
                if hadtypetoken and
                    (m_type_inquiry in current_settings.modeswitches) then
                  begin
                    { tell the caller that this is not a "unique" type }
                    hadtypetoken:=false;
                    def:=parse_type_inquiry(true);
                  end
                else
                  begin
                    message(type_e_type_id_expected);
                    def:=generrordef;
                  end;
              end;
            _ARRAY:
              array_dec(false,genericdef,genericlist);
            _SET:
              set_dec;
            _CARET:
              pointer_dec;
            _RECORD:
              begin
                consume(current_scanner.token);
                if (current_scanner.idtoken=_HELPER) and (m_advanced_records in current_settings.modeswitches) then
                  begin
                    consume(_HELPER);
                    def:=object_dec(odt_helper,name,newsym,genericdef,genericlist,nil,ht_record);
                  end
                else
                  def:=record_dec(name,newsym,genericdef,genericlist);
              end;
            _PACKED,
            _BITPACKED:
              begin
                bitpacking :=
                  (cs_bitpacking in current_settings.localswitches) or
                  (current_scanner.token = _BITPACKED);
                consume(current_scanner.token);
                if current_scanner.token=_ARRAY then
                  array_dec(bitpacking,genericdef,genericlist)
                else if current_scanner.token=_SET then
                  set_dec
                else if current_scanner.token=_FILE then
                  single_type(def,[stoAllowTypeDef])
                else
                  begin
                    oldpackrecords:=current_settings.packrecords;
                    if (not bitpacking) or
                       (current_scanner.token in [_CLASS,_OBJECT]) then
                      current_settings.packrecords:=1
                    else
                      current_settings.packrecords:=bit_alignment;
                    case current_scanner.token of
                      _CLASS :
                        begin
                          consume(_CLASS);
                          def:=object_dec(odt_class,name,newsym,genericdef,genericlist,nil,ht_none);
                        end;
                      _OBJECT :
                        begin
                          consume(_OBJECT);
                          def:=object_dec(odt_object,name,newsym,genericdef,genericlist,nil,ht_none);
                        end;
                      else begin
                        consume(_RECORD);
                        def:=record_dec(name,newsym,genericdef,genericlist);
                      end;
                    end;
                    current_settings.packrecords:=oldpackrecords;
                  end;
              end;
            _DISPINTERFACE :
              begin
                { need extra check here since interface is a keyword
                  in all pascal modes }
                if not(m_class in current_settings.modeswitches) then
                  Message(parser_f_need_objfpc_or_delphi_mode);
                consume(current_scanner.token);
                def:=object_dec(odt_dispinterface,name,newsym,genericdef,genericlist,nil,ht_none);
              end;
            _CLASS :
              begin
                consume(current_scanner.token);
                { Delphi only allows class of in type blocks }
                if (current_scanner.token=_OF) and
                   (
                    not(m_delphi in current_settings.modeswitches) or
                    (block_type=bt_type)
                   ) then
                  begin
                    consume(_OF);
                    single_type(hdef,SingleTypeOptionsInTypeBlock[block_type=bt_type]);
                    if is_class(hdef) or
                       is_objcclass(hdef) or
                       is_javaclass(hdef) then
                      def:=cclassrefdef.create(hdef)
                    else
                      if hdef.typ=forwarddef then
                        begin
                          def:=cclassrefdef.create(hdef);
                          current_module.checkforwarddefs.add(def);
                        end
                    else
                      Message1(type_e_class_or_objcclass_type_expected,hdef.typename);
                  end
                else
                if (current_scanner.idtoken=_HELPER) then
                  begin
                    consume(_HELPER);
                    def:=object_dec(odt_helper,name,newsym,genericdef,genericlist,nil,ht_class);
                  end
                else
                  def:=object_dec(default_class_type,name,newsym,genericdef,genericlist,nil,ht_none);
              end;
            _CPPCLASS :
              begin
                consume(current_scanner.token);
                def:=object_dec(odt_cppclass,name,newsym,genericdef,genericlist,nil,ht_none);
              end;
            _OBJCCLASS :
              begin
                if not(m_objectivec1 in current_settings.modeswitches) then
                  Message(parser_f_need_objc);

                consume(current_scanner.token);
                def:=object_dec(odt_objcclass,name,newsym,genericdef,genericlist,nil,ht_none);
              end;
            _INTERFACE :
              begin
                { need extra check here since interface is a keyword
                  in all pascal modes }
                if not(m_class in current_settings.modeswitches) then
                  Message(parser_f_need_objfpc_or_delphi_mode);
                consume(current_scanner.token);
                case current_settings.interfacetype of
                  it_interfacecom:
                    def:=object_dec(odt_interfacecom,name,newsym,genericdef,genericlist,nil,ht_none);
                  it_interfacecorba:
                    def:=object_dec(odt_interfacecorba,name,newsym,genericdef,genericlist,nil,ht_none);
                  it_interfacejava:
                    def:=object_dec(odt_interfacejava,name,newsym,genericdef,genericlist,nil,ht_none);
                end;
              end;
            _OBJCPROTOCOL :
               begin
                if not(m_objectivec1 in current_settings.modeswitches) then
                  Message(parser_f_need_objc);

                consume(current_scanner.token);
                def:=object_dec(odt_objcprotocol,name,newsym,genericdef,genericlist,nil,ht_none);
               end;
            _OBJCCATEGORY :
               begin
                if not(m_objectivec1 in current_settings.modeswitches) then
                  Message(parser_f_need_objc);

                consume(current_scanner.token);
                def:=object_dec(odt_objccategory,name,newsym,genericdef,genericlist,nil,ht_none);
               end;
            _OBJECT :
              begin
                consume(current_scanner.token);
                def:=object_dec(odt_object,name,newsym,genericdef,genericlist,nil,ht_none);
              end;
            _PROCEDURE,
            _FUNCTION:
              begin
                def:=procvar_dec(genericdef,genericlist,nil,true);
{$ifdef jvm}
                jvm_create_procvar_class(name,def);
{$endif}
              end;
            _ID:
              begin
                case current_scanner.idtoken of
                  _HELPER:
                    begin
                      if hadtypetoken and
                         (m_type_helpers in current_settings.modeswitches) then
                        begin
                          { reset hadtypetoken, so that calling code knows that it should not be handled
                            as a "unique" type }
                          hadtypetoken:=false;
                          consume(_HELPER);
                          def:=object_dec(odt_helper,name,newsym,genericdef,genericlist,nil,ht_type);
                        end
                      else
                        expr_type
                    end;
                  _REFERENCE:
                    begin
                      if current_settings.modeswitches*[m_blocks,m_function_references]<>[] then
                        begin
                          consume(_REFERENCE);
                          consume(_TO);
                          { don't register the def as a non-cblock function
                            reference will be converted to an interface }
                          def:=procvar_dec(genericdef,genericlist,newsym,false);
                          { could be errordef in case of a syntax error }
                          if assigned(def) and
                             (def.typ=procvardef) then
                            begin
                              include(tprocvardef(def).procoptions,po_is_function_ref);
                            end;
                        end
                      else
                        expr_type;
                    end;
                  else
                    expr_type;
                end;
              end
            else
              if (current_scanner.token=_KLAMMERAFFE) and (([m_iso,m_extpas]*current_settings.modeswitches)<>[]) then
                begin
                  consume(_KLAMMERAFFE);
                  single_type(tt2,SingleTypeOptionsInTypeBlock[block_type=bt_type]);
                  def:=cpointerdef.create(tt2);
                  if tt2.typ=forwarddef then
                    current_module.checkforwarddefs.add(def);
                end
              else
                expr_type;
         end;

         if def=nil then
          def:=generrordef;
      end;


    procedure read_anon_type(var def : tdef;parseprocvardir:boolean;genericdef:tstoreddef);
      var
        hadtypetoken : boolean;
      begin
        hadtypetoken:=false;
        read_named_type(def,nil,genericdef,nil,parseprocvardir,hadtypetoken);
      end;




    procedure add_typedconst_init_routine(def: tabstractrecorddef);
      var
        sstate: tscannerstate;
        pd: tprocdef;
      begin
        replace_scanner('tcinit_routine',sstate);
        { the typed constant initialization code is called from the class
          constructor by tnodeutils.wrap_proc_body; at this point, we don't
          know yet whether that will be necessary, because there may be
          typed constants inside method bodies -> always force the addition
          of a class constructor.

          We cannot directly add the typed constant initializations to the
          class constructor, because when it's parsed not all method bodies
          are necessarily already parsed }
        pd:=def.find_procdef_bytype(potype_class_constructor);
        { the class constructor }
        if not assigned(pd) then
          begin
            if str_parse_method_dec('constructor fpc_init_typed_consts_class_constructor;',potype_class_constructor,true,def,pd) then
              pd.synthetickind:=tsk_empty
            else
              internalerror(2011040206);
          end;
        { the initialisation helper }
        if str_parse_method_dec('procedure fpc_init_typed_consts_helper; static;',potype_procedure,true,def,pd) then
          pd.synthetickind:=tsk_tcinit
        else
          internalerror(2011040207);
        restore_scanner(sstate);
      end;


end.
