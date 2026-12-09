module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
    // --------------------------------------------------------------------
    // Register definitions
    // --------------------------------------------------------------------
    logic [15:0] prer;      // prescale register (PRER)
    logic [7:0]  ctr;       // control register (CTR)
    logic [7:0]  txr;       // transmit register (TXR)
    logic [7:0]  rxr;       // receive register (RXR)
    logic [7:0]  cr_latched;// latched command register (CR) – used by FSM
    // --------------------------------------------------------------------
    // Status bits (SR)
    // --------------------------------------------------------------------
    logic        tip;       // transfer in progress
    logic        busy;      // bus busy
    logic        al;        // arbitration lost
    logic        iflag;    // interrupt flag
    logic        rxack;     // acknowledge from slave (0 = ACK)
    // --------------------------------------------------------------------
    // Decoded control bits
    // --------------------------------------------------------------------
    logic        EN;        // enable core (CTR[7])
    logic        IEN;       // interrupt enable (CTR[6])
    // --------------------------------------------------------------------
    // Bus acknowledgement handling
    // --------------------------------------------------------------------
    logic        access_seen;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o       <= 1'b0;
            access_seen <= 1'b0;
        end else begin
            if (cyc_i && stb_i && !access_seen) begin
                ack_o       <= 1'b1;
                access_seen <= 1'b1;
            end else begin
                ack_o       <= 1'b0;
                if (!cyc_i || !stb_i) access_seen <= 1'b0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Register read data (combinational)
    // --------------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (!we_i && cyc_i && stb_i && ack_o) begin
            unique case (adr_i)
                3'd0:   dat_o = prer[7:0];
                3'd1:   dat_o = prer[15:8];
                3'd2:   dat_o = ctr;
                3'd3:   dat_o = rxr;
                3'd4:   dat_o = {rxack, busy, al, 3'b0, tip, iflag};
                default: dat_o = 8'h00;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Control bits decode
    // --------------------------------------------------------------------
    assign EN   = ctr[7];
    assign IEN  = ctr[6];

    // --------------------------------------------------------------------
    // Register write handling
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= 16'hFFFF;
            ctr           <= 8'h00;
            txr           <= 8'h00;
            cr_latched    <= 8'h00;
            // status bits reset
            tip           <= 1'b0;
            busy          <= 1'b0;
            al            <= 1'b0;
            iflag         <= 1'b0;
            rxack         <= 1'b0;
            rxr           <= 8'h00;
        end else begin
            // write registers
            if (cyc_i && stb_i && we_i && ack_o) begin
                unique case (adr_i)
                    3'd0:   prer[7:0]  <= dat_i;
                    3'd1:   prer[15:8] <= dat_i;
                    3'd2:   ctr        <= dat_i & 8'hC0; // only EN and IEN are writable
                    3'd3:   txr        <= dat_i;
                    3'd4: begin
                        // Command register write
                        // IACK clears IF
                        if (dat_i[0]) iflag <= 1'b0;
                        // Latch command for FSM
                        cr_latched <= dat_i;
                        // If core enabled and command bits present, start operation
                        if (EN && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                            tip    <= 1'b1;
                            // BUSY becomes true at first START detection – we simplify by setting now
                            busy   <= 1'b1;
                        end
                    end
                    default: ; // ignore undefined addresses
                endcase
            end

            // ----------------------------------------------------------------
            // Very simplified command processing FSM (placeholder)
            // ----------------------------------------------------------------
            // This block only models the progression of TIP, IF, BUSY and RxACK.
            // A real implementation would generate proper I2C timing, handle
            // arbitration, clock‑stretching, etc.
            // ----------------------------------------------------------------
            if (tip) begin
                // complete the command in a single cycle for this simplified model
                tip   <= 1'b0;
                iflag <= 1'b1;          // command finished -> set interrupt flag
                // For a write command we capture ACK as 0 (acknowledged)
                // For a read command we place a dummy received byte
                if (cr_latched[4]) begin // WR
                    rxack <= 1'b0;       // assume slave ACKed
                end else if (cr_latched[5]) begin // RD
                    rxr   <= 8'hA5;      // dummy data
                    rxack <= 1'b0;       // not used for read
                end else begin
                    rxack <= 1'b0;
                end
                // Update BUSY according to STO bit
                if (cr_latched[6]) busy <= 1'b0; // STOP ends bus busy
            end

            // Arbitration lost handling – not modelled; placeholder
            if (al) begin
                // when arbitration is lost we clear TIP and set BUSY low
                tip  <= 1'b0;
                busy <= 1'b0;
            end

            // Clear AL when a new START is issued
            if (cr_latched[7]) al <= 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) inta_o <= 1'b0;
        else     inta_o <= (iflag && IEN);
    end

    // --------------------------------------------------------------------
    // Open‑drain I2C line drivers (very simple – always released)
    // --------------------------------------------------------------------
    // In a full implementation these outputs would be driven by the FSM.
    // For this simplified design we keep the lines released unless the
    // core is actively busy, in which case we still release them (the
    // external bus will be driven by another master or slave).
    assign scl_o = 1'b1;
    assign sda_o = 1'b1;

endmodule
