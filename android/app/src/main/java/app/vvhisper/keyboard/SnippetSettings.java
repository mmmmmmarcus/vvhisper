package app.vvhisper.keyboard;

import android.content.Context;
import android.widget.*;
import com.google.android.material.bottomsheet.BottomSheetDialog;
import com.google.android.material.bottomsheet.BottomSheetBehavior;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.textfield.TextInputLayout;
import com.google.android.material.textfield.TextInputEditText;

final class SnippetSettings {
    private final Context context;
    private final Snippets store;
    SnippetSettings(Context context) { this.context=context; store=new Snippets(context); }
    private void notice(RuntimeException e) { Toast.makeText(context,e.getMessage(),Toast.LENGTH_SHORT).show(); }
    void edit(Snippets.Entry old, Runnable refreshed) {
        BottomSheetDialog dialog = new BottomSheetDialog(context);
        LinearLayout page = new LinearLayout(context); page.setOrientation(LinearLayout.VERTICAL);
        MaterialToolbar toolbar = new MaterialToolbar(context); toolbar.setTitle(old == null ? "Add snippet" : "Edit snippet");
        toolbar.setNavigationIcon(R.drawable.settings_back); toolbar.setNavigationIconTint(com.google.android.material.color.MaterialColors.getColor(toolbar, com.google.android.material.R.attr.colorOnSurface)); toolbar.setNavigationContentDescription("Cancel");
        toolbar.getMenu().add("Save").setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS);
        page.addView(toolbar);
        ScrollView scroll = new ScrollView(context); page.addView(scroll);
        LinearLayout fields = new LinearLayout(context); fields.setOrientation(LinearLayout.VERTICAL);
        int inset=(int)(24*context.getResources().getDisplayMetrics().density); fields.setPadding(inset,0,inset,inset); scroll.addView(fields);
        TextInputLayout nameLayout = new TextInputLayout(context), bodyLayout = new TextInputLayout(context);
        nameLayout.setHint("Abbreviation"); bodyLayout.setHint("Content");
        TextInputEditText name = new TextInputEditText(nameLayout.getContext()), body = new TextInputEditText(bodyLayout.getContext());
        name.setSingleLine(); body.setMinLines(5);
        body.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        nameLayout.addView(name); bodyLayout.addView(body); fields.addView(nameLayout); fields.addView(bodyLayout);
        for (EditText field : new EditText[] {name, body}) {
            field.setImeOptions(field.getImeOptions() | android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
            field.setImportantForAutofill(android.view.View.IMPORTANT_FOR_AUTOFILL_NO); field.setSaveEnabled(false);
        }
        if(old!=null){name.setText(old.abbreviation());body.setText(old.content());}
        TextView help = new TextView(context); help.setText("Use letters, digits or underscores, without @. Snippets are inserted only when you select them."); fields.addView(help);
        Runnable cancel=()->{
            if(name.getText().toString().equals(old==null?"":old.abbreviation()) && body.getText().toString().equals(old==null?"":old.content())) dialog.dismiss();
            else new MaterialAlertDialogBuilder(context).setMessage("Discard your changes?")
                    .setNegativeButton("Keep editing",null).setPositiveButton("Discard",(d,i)->dialog.dismiss()).show();
        };
        toolbar.setNavigationOnClickListener(v -> cancel.run());
        toolbar.setOnMenuItemClickListener(item -> { try {
            store.save(old,name.getText().toString(),body.getText().toString()); dialog.dismiss(); refreshed.run();
        } catch(RuntimeException error) { notice(error); } return true; });
        if(old!=null) {
            MaterialButton delete = new MaterialButton(context); delete.setText("Delete snippet"); fields.addView(delete);
            delete.setOnClickListener(v -> new MaterialAlertDialogBuilder(context).setMessage("Delete this snippet?")
                .setNegativeButton("Cancel",null).setPositiveButton("Delete",(d,i)->{
                    try { store.delete(old); dialog.dismiss(); refreshed.run(); } catch(RuntimeException error){ notice(error); }
                }).show());
        }
        dialog.setContentView(page); dialog.setCanceledOnTouchOutside(false);
        dialog.setOnKeyListener((d,k,e)->{if(k!=android.view.KeyEvent.KEYCODE_BACK)return false;
            if(e.getAction()==android.view.KeyEvent.ACTION_UP)cancel.run();return true;});
        dialog.getBehavior().setDraggable(false); dialog.getBehavior().setState(BottomSheetBehavior.STATE_EXPANDED);
        dialog.show();
    }
}
