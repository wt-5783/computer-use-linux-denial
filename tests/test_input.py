import io
from contextlib import nullcontext
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'lib'))
import denial_input as m


class Input(unittest.TestCase):
    def test_known_native_parent_only(self):
        self.assertTrue(m.is_mcp_caller('/usr/bin/computer-use-linux', 'Denial', '/home/test'))
        self.assertTrue(m.is_mcp_caller('/usr/bin/computer-use-linux (deleted)', 'Denial', '/home/test'))
        self.assertFalse(m.is_mcp_caller('/usr/bin/computer-use-linux', 'GNOME', '/home/test'))
        for base in ('.local/lib/node_modules', '.pi/agent/npm/node_modules'):
            path=f'/home/test/{base}/@agent-sh/computer-use-linux/npm/bin/computer-use-linux-linux-arm64'
            self.assertTrue(m.is_mcp_caller(path, 'Denial', '/home/test'))
            self.assertFalse(m.is_mcp_caller(path, 'GNOME', '/home/test'))
        self.assertFalse(m.is_mcp_caller('/usr/bin/bash', 'Denial', '/home/test'))
        self.assertFalse(m.is_mcp_caller('/tmp/computer-use-linux-linux-arm64', 'Denial', '/home/test'))

    def test_npm_retired_running_binary(self):
        parent='/home/test/.pi/agent/npm/node_modules/@agent-sh/.computer-use-linux-qUYxVz6l/npm/bin/computer-use-linux-linux-arm64'
        self.assertTrue(m.is_mcp_caller(parent+' (deleted)','Denial','/home/test'))
        self.assertFalse(m.is_mcp_caller(parent,'Denial','/home/test'))

    def test_literal_stdin_unicode(self):
        self.assertEqual(m.parse_text(['-'], io.BytesIO('中文 Ω'.encode())), '中文 Ω')

    def test_option_looking_literal(self):
        self.assertEqual(m.parse_text(['--', '-k Return'], None), '-k Return')

    def test_reject_key_commands(self):
        with self.assertRaises(ValueError): m.parse_text(['-k','Return'], None)

    def test_reject_nul_and_large_and_bad_utf8(self):
        for data in (b'\0', b'x'*131072, b'\xff'):
            with self.assertRaises((ValueError,UnicodeDecodeError)):
                m.parse_text(['-'], io.BytesIO(data))

    def test_insert_at_caret(self):
        self.assertEqual(m.replacement('abcd',2,[],'中文'),('ab中文cd',4))

    def test_replace_selection(self):
        self.assertEqual(m.replacement('abcde',5,[(1,4)],'Ω'),('aΩe',2))

    def test_invalid_selections_refused(self):
        for caret,sel in [(-1,[]),(10,[]),(0,[(4,2)]),(0,[(0,1),(2,3)])]:
            with self.assertRaises(ValueError):m.replacement('abcde',caret,sel,'x')

    def test_unknown_unicode_no_keyboard_fallback(self):
        with patch.object(m,'focused_native',return_value={'id':1}),patch.object(m,'find_editable',return_value=None),patch.object(m,'send_native_text',side_effect=RuntimeError('no endpoint')),patch.object(m.subprocess,'run') as run:
            with self.assertRaises(RuntimeError):m.send_text('中文')
            run.assert_not_called()

    def test_unicode_uses_native_endpoint_not_keyboard(self):
        with patch.object(m,'focused_native',return_value={'id':1}),patch.object(m,'find_editable',return_value=None),patch.object(m,'send_native_text',return_value='native') as native,patch.object(m.subprocess,'run') as run:
            self.assertEqual(m.send_text('中文'),'native')
            native.assert_called_once_with('中文',{'id':1});run.assert_not_called()

    def test_native_endpoint_policy(self):
        state={'locked':False,'overlay':False,'focused_window_id':1,'text_input':{'active':True,'legacy':False,'window_id':1,'activation_serial':3,'content_hint':0,'content_purpose':13}}
        self.assertEqual(m.validate_native_text_state(state,1)['activation_serial'],3)
        import copy
        for key,value in [('active',False),('legacy',True),('activation_serial',0),('content_hint',64),('content_hint',128),('content_purpose',8),('content_purpose',9)]:
            bad=copy.deepcopy(state);bad['text_input'][key]=value
            with self.subTest(key=key,value=value),self.assertRaises(RuntimeError):m.validate_native_text_state(bad,1)
        for key,value in [('locked',True),('overlay',True),('focused_window_id',2),('text_input',None)]:
            bad=copy.deepcopy(state);bad[key]=value
            with self.subTest(key=key),self.assertRaises(RuntimeError):m.validate_native_text_state(bad,1)

    def test_native_receipt_must_match_request(self):
        import denial_bridge
        state={'locked':False,'overlay':False,'focused_window_id':1,'activation_revision':4,'text_input':{'active':True,'legacy':False,'window_id':1,'activation_serial':3,'content_hint':0,'content_purpose':13}}
        with patch.object(denial_bridge,'native_state',return_value=state),patch.object(denial_bridge,'native_call',return_value={'text_delivery':{'request_id':'wrong','window_id':1,'dispatched':True}}) as call:
            with self.assertRaisesRegex(RuntimeError,'do not replay'):m.send_native_text('中文',{'id':1})
            call.assert_called_once()

    def test_native_unicode_control_refused_before_dispatch(self):
        import denial_bridge
        state={'locked':False,'overlay':False,'focused_window_id':1,'activation_revision':4,'text_input':{'active':True,'legacy':False,'window_id':1,'activation_serial':3,'content_hint':0,'content_purpose':13}}
        with patch.object(denial_bridge,'native_state',return_value=state),patch.object(denial_bridge,'native_call') as call:
            with self.assertRaises(RuntimeError):m.send_native_text('中文\x1b',{'id':1})
            call.assert_not_called()

    def test_native_unicode_sdk_limit_refused_before_dispatch(self):
        import denial_bridge
        state={'locked':False,'overlay':False,'focused_window_id':1,'activation_revision':4,'text_input':{'active':True,'legacy':False,'activation_serial':3,'content_hint':0,'content_purpose':13}}
        with patch.object(denial_bridge,'native_state',return_value=state),patch.object(denial_bridge,'native_call') as call:
            with self.assertRaisesRegex(RuntimeError,'4096-byte'):m.send_native_text('汉'*1366,{'id':1})
            call.assert_not_called()

    def test_unknown_ascii_uses_private_stdin(self):
        with patch.object(m,'focused_native',return_value={'id':1}),patch.object(m,'find_editable',return_value=None),patch.object(m,'literal_keyboard_mode',return_value=nullcontext()),patch.object(m.subprocess,'run') as run:
            m.send_text('abc\n')
            self.assertEqual(run.call_args.args[0],['/usr/bin/ydotool','type','--file','-'])
            self.assertEqual(run.call_args.kwargs['input'],b'abc\n')

    def test_changed_focus_no_keyboard(self):
        with patch.object(m,'focused_native',side_effect=[{'id':1},{'id':2}]),patch.object(m,'find_editable',return_value=None),patch.object(m.subprocess,'run') as run:
            with self.assertRaises(RuntimeError):m.send_text('abc')
            run.assert_not_called()

    def test_ime_restored_after_input_failure(self):
        with patch.object(m,'ime_status',side_effect=[2,1,2]),patch.object(m.subprocess,'run') as run:
            with self.assertRaisesRegex(RuntimeError,'test failure'):
                with m.literal_keyboard_mode():raise RuntimeError('test failure')
            self.assertEqual([c.args[0] for c in run.call_args_list],[['/usr/bin/fcitx5-remote','-c'],['/usr/bin/fcitx5-remote','-o']])

    def test_inactive_ime_is_not_toggled(self):
        with patch.object(m,'ime_status',return_value=1),patch.object(m.subprocess,'run') as run:
            with m.literal_keyboard_mode():pass
            run.assert_not_called()

    def test_ime_failure_before_input_is_refused_and_restored(self):
        with patch.object(m,'ime_status',side_effect=[2,2,2]),patch.object(m.subprocess,'run'):
            with self.assertRaisesRegex(RuntimeError,'deactivate'):
                with m.literal_keyboard_mode():self.fail('must not dispatch')

    def test_failed_verification_not_replayed(self):
        field=Mock(); iface=field.get_text_iface.return_value
        iface.get_text.side_effect=['before','before','wrong'];iface.get_n_selections.return_value=0;iface.get_caret_offset.return_value=6
        with patch.object(m,'focused_native',return_value={'id':1}),patch.object(m,'find_editable',return_value=field),patch.object(m,'text_interface',return_value=iface),patch.object(m.subprocess,'run') as run:
            with self.assertRaises(RuntimeError):m.send_text('中文')
            field.get_editable_text_iface.return_value.set_text_contents.assert_called_once_with('before中文')
            run.assert_not_called()

    def test_verified_insertion(self):
        field=Mock();iface=field.get_text_iface.return_value
        iface.get_text.side_effect=['ab','ab','a中文b'];iface.get_n_selections.return_value=0;iface.get_caret_offset.return_value=1
        with patch.object(m,'focused_native',return_value={'id':1}),patch.object(m,'find_editable',return_value=field),patch.object(m,'text_interface',return_value=iface):
            self.assertIn('verified',m.send_text('中文'))
            iface.set_caret_offset.assert_called_once_with(3)
