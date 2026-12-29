#!/usr/bin/env python3
'''
Script to check correct form of class definitions, both for Lua and LuaLS.

Lua requires

    class "Foo" (Bar)

LuaLS requires

    ---@class Foo: Bar
    (other '---' or empty lines)
    ---@overload fun(ARGS): Foo
    local Foo = _G["Foo"] ---@type Foo

where ARGS is a comma-separated list of type names.

with LuaLS below Lua in the same file due to using '_G["Foo"]' which
retrieves the global Foo class created by 'class "Foo"'.
'''


import os
import sys
from collections import defaultdict
from collections import abc
from dataclasses import dataclass
from enum import Enum
import re
from typing import Optional

# {{{ def get_lua_files(lua_root):
def get_lua_files(lua_root):
    '''
    Get the paths of the *.lua files (except for the *.d.lua files).

    @param lua_root: Root of the tree to search for Lua files.
    @return File paths of all found Lua files.
    '''
    lua_files = []
    for path, dirs, fnames in os.walk(lua_root):
        # Avoid processing the 'languages' directory in a next iteration.
        if 'languages' in dirs:
            dirs.remove('languages')

        for fname in fnames:
            # Skip *.d.lua and anything not *.lua
            if not fname.endswith('.lua') or fname.endswith('.d.lua'):
                continue

            fpath = os.path.join(path, fname)
            lua_files.append(fpath)

    return lua_files
# }}}
# {{{ def read_file(fpath):
def read_file(fpath):
    '''
    Read the lines of the indicated file.
    '''
    with open(fpath, encoding='utf-8') as handle:
        lines = []
        for line in handle:
            lines.append(line.rstrip())

        return lines
# }}}

class ClassLineType(Enum):
    RUNTIME_CLASS_NAME      = "runtime_class_name"
    RUNTIME_PARENT_NAME     = "runtime_parent_name"
    EDITOR_CLASS_NAME       = "editor_class_name"
    EDITOR_PARENT_NAME      = "editor_parent_name"
    EDITOR_OVERLOAD_NAME    = "editor_overload_name"
    EDITOR_LOCAL_CLASS_NAME = "editor_local_class_name"
    EDITOR_LOCAL_G_NAME     = "editor_local_G_name"
    EDITOR_LOCAL_TYPE_NAME  = "editor_local_type_name"


@dataclass
class ClassLineInfo:
    class_name: Optional[str] # Name of the class described by the info.
    class_line_type: ClassLineType
    text: Optional[str]
    file_path: str
    line_number: int  # 1-based.


# {{{ def collect_class_line_info(fpath: str) -> collections.abc.Iterable[ClassLineInfo]:
def collect_class_line_info(fpath: str) -> abc.Iterable[ClassLineInfo]:
    lines = read_file(fpath)

    # Handle runtime class definitions for the entire file.
    cldef_pat = re.compile(' *class +"([A-Za-z0-9]+)"( *[(]([A-Za-z0-9]+)[)])?( .*)?')
    for i, line in enumerate(lines):
        # Skip empty line.
        if not line:
            continue

        m = cldef_pat.fullmatch(line)
        if m:
            class_name = m.group(1)
            parent_name = m.group(3)

            cli = ClassLineInfo(class_name, ClassLineType.RUNTIME_CLASS_NAME,
                    class_name, fpath, i + 1)
            yield cli
            if parent_name:
                cli = ClassLineInfo(class_name, ClassLineType.RUNTIME_PARENT_NAME,
                        parent_name, fpath, i + 1)
                yield cli


    # Handle editor class definitions for the entire file.
    cldef_pat = re.compile('--- *@class ([A-Z][A-Za-z0-9_]+)(: +([A-Z][A-Za-z0-9_]+))?')
    overload = re.compile('--- *@overload +fun *[(][^)]* *[)] *: +([A-Z][A-Za-z0-9_]+)')
    local_pat = re.compile('local +([A-Z][A-Za-z0-9_]+) *= *'
                    '_G\\["([A-Z][A-Za-z0-9_]+)"\\] +--- *@type +([A-Z][A-Za-z0-9_]+)')

    last_class_name = None # Causes 'None' for ClassLineInfo.class_name for bad files.
    for i, line in enumerate(lines):
        # Skip empty line.
        if not line:
            continue

        # Check for a 'local X = _G["X"] ---@type X' line if processing a class definition.
        if last_class_name:
            m = local_pat.fullmatch(line)
            if m:
                local_name = m.group(1)
                cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_LOCAL_CLASS_NAME,
                        local_name, fpath, i + 1)
                yield cli

                g_name = m.group(2)
                cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_LOCAL_G_NAME,
                        g_name, fpath, i + 1)
                yield cli

                type_name = m.group(3)
                cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_LOCAL_TYPE_NAME,
                        type_name, fpath, i + 1)
                yield cli
                continue

        if not line.lstrip().startswith('---'):
            # Something non-empty and not LuaLS docs. We're done with this line.
            last_class_name = None
            continue

        # Check for a '---@class X' line.
        m = cldef_pat.fullmatch(line)
        if m:
            class_name = m.group(1)
            parent_name = m.group(3)

            last_class_name = class_name
            cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_CLASS_NAME,
                    class_name, fpath, i + 1)
            yield cli

            if parent_name:
                cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_PARENT_NAME,
                        parent_name, fpath, i + 1)
                yield cli
            continue

        # Check for a '---@overload fun(..): X' line if processing a LuaLS class.
        if last_class_name:
            m = overload.fullmatch(line)
            if m:
                class_name = m.group(1)
                cli = ClassLineInfo(last_class_name, ClassLineType.EDITOR_OVERLOAD_NAME,
                        class_name, fpath, i + 1)
                yield cli
                continue

        # Other '---' line. Skip it.
        continue
# }}}

@dataclass
class Report:
    file_path: str
    message: str
    line_number: int # 1-based, 0 means 'entire file' or 'unknown'.

class ClassOverview:
    def __init__(self, clname):
        self.cl_name = clname # Authoritative name of the class for this overview.

        self.runtime_clname_info = None
        self.runtime_parent_info = None
        self.editor_clname_info = None
        self.editor_parent_info = None
        self.editor_overload_info = None
        self.editor_local_clname_info = None
        self.editor_local_g_info = None
        self.editor_local_type_info = None

    def get_entries(self):
        entries = []
        if self.runtime_clname_info is not None:
            entries.append(self.runtime_clname_info)
        if self.runtime_parent_info is not None:
            entries.append(self.runtime_parent_info)
        if self.editor_clname_info is not None:
            entries.append(self.editor_clname_info)
        if self.editor_parent_info is not None:
            entries.append(self.editor_parent_info)
        if self.editor_overload_info is not None:
            entries.append(self.editor_overload_info)
        if self.editor_local_clname_info is not None:
            entries.append(self.editor_local_clname_info)
        if self.editor_local_g_info is not None:
            entries.append(self.editor_local_g_info)
        if self.editor_local_type_info is not None:
            entries.append(self.editor_local_type_info)

        return entries

# {{{    def merge_info(self, cl_info, err_messages: list[Report]):
    def _create_add_report(self, accepted, unaccepted, err_messages):
        msg = (f'Some class definition information of class "{accepted.class_name}" '
                'is also available at line '
                f'{accepted.line_number} of file "{accepted.file_path}".')
        err_messages.append(Report(unaccepted.file_path, msg, unaccepted.line_number))

    def merge_info(self, cl_info, err_messages: list[Report]):
        '''
        Merge information found in the Lua files into the overview.
        report an error for duplicate information.
        '''
        if cl_info.class_line_type == ClassLineType.RUNTIME_CLASS_NAME:
            if self.runtime_clname_info is None:
                self.runtime_clname_info = cl_info
            else:
                self._create_add_report(self.runtime_clname_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.RUNTIME_PARENT_NAME:
            if self.runtime_parent_info is None:
                self.runtime_parent_info = cl_info
            else:
                self._create_add_report(self.runtime_parent_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_CLASS_NAME:
            if self.editor_clname_info is None:
                self.editor_clname_info = cl_info
            else:
                self._create_add_report(self.editor_clname_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_PARENT_NAME:
            if self.editor_parent_info is None:
                self.editor_parent_info = cl_info
            else:
                self._create_add_report(self.editor_parent_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_OVERLOAD_NAME:
            if self.editor_overload_info is None:
                self.editor_overload_info = cl_info
            else:
                self._create_add_report(self.editor_overload_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_LOCAL_CLASS_NAME:
            if self.editor_local_clname_info is None:
                self.editor_local_clname_info = cl_info
            else:
                self._create_add_report(self.editor_local_clname_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_LOCAL_G_NAME:
            if self.editor_local_g_info is None:
                self.editor_local_g_info = cl_info
            else:
                self._create_add_report(self.editor_local_g_info, cl_info, err_messages)

        elif cl_info.class_line_type == ClassLineType.EDITOR_LOCAL_TYPE_NAME:
            if self.editor_local_type_info is None:
                self.editor_local_type_info = cl_info
            else:
                self._create_add_report(self.editor_local_type_info, cl_info, err_messages)

        else:
            raise AssertionError(f'unexpected ClassLineType "{cl_info}" found.')
# }}}

    def check_overview(self, err_messages: list[Report]):
        '''
        Check the collected information. The list reports is appended in-place.
        '''
        if not self._check_filenames(err_messages):
            # Require everything of a class definition in a single file before more careful checks.
            return

        self._check_class_name(err_messages)
        self._check_parent_name(err_messages)
        self._check_runtime_vs_editor(err_messages)

    def _check_filenames(self, err_messages: list[Report]):
        file_paths = {} # File-path to line number.
        for info in self.get_entries():
            if info.file_path not in file_paths:
                file_paths[info.file_path] = info.line_number

        if len(file_paths) > 1:
            for fp, lnum in file_paths.items():
                err_messages.append(Report(fp,
                        f'Class "{self.cl_name}" is partly defined. It '
                        'should be completely defined in a single file', lnum))
            return False
        return True

    def _check_class_name(self, err_messages: list[Report]):
        cl_name_info = None
        for info in self.get_entries():
            if (info.class_line_type == ClassLineType.RUNTIME_CLASS_NAME
                    or info.class_line_type == ClassLineType.EDITOR_CLASS_NAME
                    or info.class_line_type == ClassLineType.EDITOR_OVERLOAD_NAME
                    or info.class_line_type == ClassLineType.EDITOR_LOCAL_CLASS_NAME
                    or info.class_line_type == ClassLineType.EDITOR_LOCAL_G_NAME
                    or info.class_line_type == ClassLineType.EDITOR_LOCAL_TYPE_NAME):
                if cl_name_info is None:
                    cl_name_info = info
                elif info.class_name != cl_name_info.class_name:
                    mesg = (f'Class name "{info.class_name}" at line {info.line_number} '
                            'does not match with name "{cl_name_info.class_name}".')
                    err_messages.append(Report(cl_name_info.file_path, msg,
                            cl_name_info.line_number))

    def _check_parent_name(self, err_messages: list[Report]):
        for info in self.get_entries():
            rpi = self.runtime_parent_info
            epi = self.editor_parent_info
            if rpi is not None and epi is not None and rpi.class_name != epi.class_name:
                rpi_parent = rpi.class_name if rpi.class_name else '<no-parent>'
                epi_parent = epi.class_name if epi.class_name else '<no-parent>'
                mesg = (f'Parent class name "{epi_parent}" at line {epi.line_number} '
                        'does not match with parent name "{rpi_parent}".')
                err_messages.append(Report(rpi.file_path, msg, rpi.line_number))

    def _check_runtime_vs_editor(self, err_messages):
        if self.runtime_clname_info is None:
            # There is no runtime class. A 'local _G".."]' line should not exist
            # either since there is no definition to retrieve.
            if self.editor_local_g_info is not None:
                mesg = "Local line is not allowed without a runtime class definition."
                err_messages.append(Report(self.editor_local_g_info.file_path, mesg,
                        self.editor_local_g_info.line_number))

            # Without runtime definition, the LuaLS class definition is purely
            # documentation. Allow anything.
            return

        if self.editor_local_g_info is not None:
            # A runtime class line and a local _G[".."] line exist. The latter
            # should be below the former.
            if self.runtime_clname_info.line_number > self.editor_local_g_info.line_number:
                mesg = ("Runtime class definition should be before the 'local' "
                        f"line {self.editor_local_g_info.line_number}.")
                err_messages.append(Report(self.runtime_clname_info.file_path, mesg,
                        self.runtime_clname_info.line_number))

        # A runtime class exists. Require the editor class lines as well.
        err_fpath = self.runtime_clname_info.file_path
        err_line = self.runtime_clname_info.line_number
        cln = self.cl_name
        if self.editor_clname_info is None:
            mesg = f'Missing "---@class {cln}" line for the class.'
            err_messages.append(Report(err_fpath, mesg, err_line))
        else:
            # An editor class exists; use it to report other missing parts of it.
            err_fpath = self.editor_clname_info.file_path
            err_line = self.editor_clname_info.line_number

        if self.editor_overload_info is None:
            mesg = f'Missing "---@overload fun(..): {cln}" line for the class.'
            err_messages.append(Report(err_fpath, mesg, err_line))

        if self.editor_local_clname_info is None:
            mesg = f'Missing \'local {cln} = _G["{cln}"] ---@type {cln}\' line.'
            err_messages.append(Report(err_fpath, mesg, err_line))


def format_reports(reports):
    lines = ['=' * 60, None] # Second line fixed afterwards.
    total_reports = 0

    last_file = None
    last_report = None
    for report in sorted(reports, key=lambda f: (f.file_path, f.line_number)):
        # Suppress duplicate reports.
        if last_report is not None:
            if (last_report.file_path == report.file_path
                    and last_report.message == report.message
                    and last_report.line_number == report.line_number):
                continue

        last_report = report
        total_reports = total_reports + 1

        if last_file != report.file_path:
            if lines:
                lines.append('')
            lines.append('─' * 60)
            lines.append(f'Path: {report.file_path}')
            lines.append('')
            last_file = report.file_path

        if report.line_number >= 1:
            line_text = f'line {report.line_number}'
        else:
            line_text = 'unknown line'

        lines.append(f'  Error at {line_text}: {report.message}')

    # Adapt the first line to the number of found errors.
    if total_reports == 1:
        lines[1] = f"Found {total_reports} error"
    else:
        lines[1] = f"Found {total_reports} errors"

    if total_reports == 0:
        return []
    return lines



def main():
    lua_root = os.path.join(os.path.dirname(__file__), "..", "CorsixTH", "Lua")
    fpaths = get_lua_files(lua_root)

    err_messages: list[Report] = []

    # Find and merge information about individual class definitions for all Lua files.
    classes: dict[str,ClassOverview] = {} # Found results for each class name.
    for fpath in fpaths:
        # For every file, stream the class information, and store it by the last seen
        # class definition (either 'class "NAME"' or '@class NAME').
        for cl_info in collect_class_line_info(fpath):
            overview = classes.get(cl_info.class_name)
            if not overview:
                overview = ClassOverview(cl_info.class_name)
                classes[cl_info.class_name] = overview

            overview.merge_info(cl_info, err_messages)

    for cls in classes.values():
        cls.check_overview(err_messages)

    # Format found errors (if any exist)
    lines = format_reports(err_messages)
    if lines:
        for line in lines:
            print(line)
        sys.exit(1)
    else:
        print("No issues found in class definitions")
    sys.exit(0)

if __name__ == '__main__':
    main()
