namespace FixtureLayoutPanels
{
    partial class LayoutPanelForm
    {
        private System.ComponentModel.IContainer components = null;

        protected override void Dispose(bool disposing)
        {
            if (disposing && (components != null))
            {
                components.Dispose();
            }
            base.Dispose(disposing);
        }

        private void InitializeComponent()
        {
            this.tlpGrid = new System.Windows.Forms.TableLayoutPanel();
            this.btnCell = new System.Windows.Forms.Button();
            this.flpRow = new System.Windows.Forms.FlowLayoutPanel();
            this.pnlNested = new System.Windows.Forms.Panel();
            this.btnGrandchild = new System.Windows.Forms.Button();
            this.splMain = new System.Windows.Forms.SplitContainer();
            this.btnPane1 = new System.Windows.Forms.Button();
            this.btnPane2 = new System.Windows.Forms.Button();
            this.btnOutside = new System.Windows.Forms.Button();
            this.tlpGrid.SuspendLayout();
            this.flpRow.SuspendLayout();
            this.pnlNested.SuspendLayout();
            ((System.ComponentModel.ISupportInitialize)(this.splMain)).BeginInit();
            this.splMain.Panel1.SuspendLayout();
            this.splMain.Panel2.SuspendLayout();
            this.splMain.SuspendLayout();
            this.SuspendLayout();
            //
            // tlpGrid
            //
            this.tlpGrid.ColumnCount = 2;
            this.tlpGrid.Controls.Add(this.btnCell, 0, 0);
            this.tlpGrid.Location = new System.Drawing.Point(12, 12);
            this.tlpGrid.Name = "tlpGrid";
            this.tlpGrid.RowCount = 1;
            this.tlpGrid.Size = new System.Drawing.Size(220, 60);
            this.tlpGrid.TabIndex = 0;
            //
            // btnCell
            //
            this.btnCell.Location = new System.Drawing.Point(3, 3);
            this.btnCell.Name = "btnCell";
            this.btnCell.Size = new System.Drawing.Size(75, 23);
            this.btnCell.TabIndex = 0;
            this.btnCell.Text = "Cell";
            this.btnCell.UseVisualStyleBackColor = true;
            //
            // flpRow
            //
            this.flpRow.Controls.Add(this.pnlNested);
            this.flpRow.Location = new System.Drawing.Point(12, 84);
            this.flpRow.Name = "flpRow";
            this.flpRow.Size = new System.Drawing.Size(220, 70);
            this.flpRow.TabIndex = 1;
            //
            // pnlNested
            //
            this.pnlNested.Controls.Add(this.btnGrandchild);
            this.pnlNested.Location = new System.Drawing.Point(3, 3);
            this.pnlNested.Name = "pnlNested";
            this.pnlNested.Size = new System.Drawing.Size(120, 44);
            this.pnlNested.TabIndex = 0;
            //
            // btnGrandchild
            //
            this.btnGrandchild.Location = new System.Drawing.Point(8, 8);
            this.btnGrandchild.Name = "btnGrandchild";
            this.btnGrandchild.Size = new System.Drawing.Size(80, 23);
            this.btnGrandchild.TabIndex = 0;
            this.btnGrandchild.Text = "Grand";
            this.btnGrandchild.UseVisualStyleBackColor = true;
            //
            // splMain
            //
            this.splMain.Location = new System.Drawing.Point(12, 166);
            this.splMain.Name = "splMain";
            this.splMain.Panel1.Controls.Add(this.btnPane1);
            this.splMain.Panel2.Controls.Add(this.btnPane2);
            this.splMain.Size = new System.Drawing.Size(220, 80);
            this.splMain.SplitterDistance = 100;
            this.splMain.TabIndex = 2;
            //
            // btnPane1
            //
            this.btnPane1.Location = new System.Drawing.Point(6, 6);
            this.btnPane1.Name = "btnPane1";
            this.btnPane1.Size = new System.Drawing.Size(75, 23);
            this.btnPane1.TabIndex = 0;
            this.btnPane1.Text = "Pane 1";
            this.btnPane1.UseVisualStyleBackColor = true;
            //
            // btnPane2
            //
            this.btnPane2.Location = new System.Drawing.Point(6, 6);
            this.btnPane2.Name = "btnPane2";
            this.btnPane2.Size = new System.Drawing.Size(75, 23);
            this.btnPane2.TabIndex = 0;
            this.btnPane2.Text = "Pane 2";
            this.btnPane2.UseVisualStyleBackColor = true;
            //
            // btnOutside
            //
            this.btnOutside.Location = new System.Drawing.Point(12, 260);
            this.btnOutside.Name = "btnOutside";
            this.btnOutside.Size = new System.Drawing.Size(90, 23);
            this.btnOutside.TabIndex = 3;
            this.btnOutside.Text = "Outside";
            this.btnOutside.UseVisualStyleBackColor = true;
            //
            // LayoutPanelForm
            //
            this.AutoScaleDimensions = new System.Drawing.SizeF(7F, 15F);
            this.AutoScaleMode = System.Windows.Forms.AutoScaleMode.Font;
            this.ClientSize = new System.Drawing.Size(260, 300);
            this.Controls.Add(this.tlpGrid);
            this.Controls.Add(this.flpRow);
            this.Controls.Add(this.splMain);
            this.Controls.Add(this.btnOutside);
            this.Name = "LayoutPanelForm";
            this.Text = "LayoutPanelForm";
            this.tlpGrid.ResumeLayout(false);
            this.flpRow.ResumeLayout(false);
            this.pnlNested.ResumeLayout(false);
            this.splMain.Panel1.ResumeLayout(false);
            this.splMain.Panel2.ResumeLayout(false);
            ((System.ComponentModel.ISupportInitialize)(this.splMain)).EndInit();
            this.splMain.ResumeLayout(false);
            this.ResumeLayout(false);
        }

        private System.Windows.Forms.TableLayoutPanel tlpGrid;
        private System.Windows.Forms.Button btnCell;
        private System.Windows.Forms.FlowLayoutPanel flpRow;
        private System.Windows.Forms.Panel pnlNested;
        private System.Windows.Forms.Button btnGrandchild;
        private System.Windows.Forms.SplitContainer splMain;
        private System.Windows.Forms.Button btnPane1;
        private System.Windows.Forms.Button btnPane2;
        private System.Windows.Forms.Button btnOutside;
    }
}
