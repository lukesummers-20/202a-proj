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

    typedef enum logic [3:0] {
        IDLE, RS_A, FS_A, FS_B,
        B_S0, B_S1, B_S2, B_S3,
        ST_A, ST_B, ST_C, ST_D
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, tsh, rsh;
    logic [3:0]  bitcnt;
    logic [16:0] cnt;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic        tip, ifl, al, rxack, busy, held;
    logic        scl_prev, sda_prev;

    // previous-sample registers (no reset; always track the inputs)
    always_ff @(posedge clk) begin
        scl_prev <= scl_i;
        sda_prev <= sda_i;
    end

    logic start_det, stop_det;
    assign start_det = scl_i & scl_prev & ~sda_i &  sda_prev;
    assign stop_det  = scl_i & scl_prev &  sda_i & ~sda_prev;

    logic [16:0] lim;
    logic        slot_done;
    assign lim       = {1'b0, prer} + 17'd1;
    assign slot_done = (cnt == lim);

    logic do_acc;
    assign do_acc = cyc_i & stb_i & ~ack_o;

    logic chk, in_hi, lost, next_sda;
    assign chk   = (c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8) && c_ack);
    assign in_hi = (state == B_S2) || (state == B_S3);
    assign lost  = in_hi & ((scl_i & chk & sda_o & ~sda_i) | stop_det);

    always_comb begin
        if (c_wr)
            next_sda = (bitcnt < 4'd8) ? tsh[7] : 1'b1;
        else
            next_sda = (bitcnt < 4'd8) ? 1'b1 : c_ack;
    end

    assign inta_o = ifl & ien;

    logic cmd_go;
    assign cmd_go = dat_i[6] | dat_i[5] | dat_i[4];

    always_ff @(posedge clk) begin
        if (rst) begin
            prer   <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            tsh    <= 8'h00;
            rsh    <= 8'h00;
            bitcnt <= 4'd0;
            cnt    <= 17'd0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            tip    <= 1'b0;
            ifl    <= 1'b0;
            al     <= 1'b0;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            held   <= 1'b0;
            state  <= IDLE;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= do_acc;

            if (start_det) busy <= 1'b1;
            if (stop_det)  busy <= 1'b0;

            // register accesses
            if (do_acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (!(cmd_go && !en)) begin
                                if (dat_i[0]) ifl <= 1'b0;
                                if (cmd_go && state == IDLE) begin
                                    c_sto  <= dat_i[6];
                                    c_rd   <= dat_i[5];
                                    c_wr   <= dat_i[4];
                                    c_ack  <= dat_i[3];
                                    tsh    <= txr;
                                    bitcnt <= 4'd0;
                                    cnt    <= 17'd0;
                                    tip    <= dat_i[5] | dat_i[4];
                                    if (dat_i[7]) al <= 1'b0;
                                    if (dat_i[7]) begin
                                        if (held) begin
                                            sda_o <= 1'b1;
                                            state <= RS_A;
                                        end else begin
                                            scl_o <= 1'b1;
                                            sda_o <= 1'b1;
                                            state <= FS_A;
                                        end
                                    end else if (dat_i[5] | dat_i[4]) begin
                                        if (held) begin
                                            sda_o <= dat_i[4] ? txr[7] : 1'b1;
                                            state <= B_S1;
                                        end else begin
                                            scl_o <= 1'b0;
                                            state <= B_S0;
                                        end
                                    end else begin
                                        if (!held) scl_o <= 1'b0;
                                        state <= ST_A;
                                    end
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= {en, ien, 6'b000000};
                        3'd3: dat_o <= rxr;
                        3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, ifl};
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // state machine
            case (state)
                IDLE: ;
                RS_A: begin
                    if (slot_done) begin
                        scl_o <= 1'b1;
                        cnt   <= 17'd0;
                        state <= FS_A;
                    end else cnt <= cnt + 17'd1;
                end
                FS_A: begin
                    if (scl_i && sda_i) begin
                        if (slot_done) begin
                            sda_o <= 1'b0;
                            held  <= 1'b1;
                            cnt   <= 17'd0;
                            state <= FS_B;
                        end else cnt <= cnt + 17'd1;
                    end else cnt <= 17'd0;
                end
                FS_B: begin
                    if (slot_done) begin
                        scl_o <= 1'b0;
                        cnt   <= 17'd0;
                        state <= B_S0;
                    end else cnt <= cnt + 17'd1;
                end
                B_S0: begin
                    if (slot_done) begin
                        sda_o <= next_sda;
                        cnt   <= 17'd0;
                        state <= B_S1;
                    end else cnt <= cnt + 17'd1;
                end
                B_S1: begin
                    if (slot_done) begin
                        scl_o <= 1'b1;
                        cnt   <= 17'd0;
                        state <= B_S2;
                    end else cnt <= cnt + 17'd1;
                end
                B_S2: begin
                    if (scl_i) begin
                        if (slot_done) begin
                            if (bitcnt < 4'd8) begin
                                if (c_rd) rsh <= {rsh[6:0], sda_i};
                            end else begin
                                if (c_wr) rxack <= sda_i;
                            end
                            cnt   <= 17'd0;
                            state <= B_S3;
                        end else cnt <= cnt + 17'd1;
                    end else cnt <= 17'd0;
                end
                B_S3: begin
                    if (slot_done) begin
                        scl_o <= 1'b0;
                        cnt   <= 17'd0;
                        if (bitcnt == 4'd8) begin
                            if (c_sto) state <= ST_A;
                            else begin
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                                state <= IDLE;
                                if (c_rd) rxr <= rsh;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            tsh    <= {tsh[6:0], 1'b0};
                            state  <= B_S0;
                        end
                    end else cnt <= cnt + 17'd1;
                end
                ST_A: begin
                    if (slot_done) begin
                        sda_o <= 1'b0;
                        cnt   <= 17'd0;
                        state <= ST_B;
                    end else cnt <= cnt + 17'd1;
                end
                ST_B: begin
                    if (slot_done) begin
                        scl_o <= 1'b1;
                        cnt   <= 17'd0;
                        state <= ST_C;
                    end else cnt <= cnt + 17'd1;
                end
                ST_C: begin
                    if (scl_i) begin
                        if (slot_done) begin
                            sda_o <= 1'b1;
                            cnt   <= 17'd0;
                            state <= ST_D;
                        end else cnt <= cnt + 17'd1;
                    end else cnt <= 17'd0;
                end
                ST_D: begin
                    if (slot_done) begin
                        ifl   <= 1'b1;
                        tip   <= 1'b0;
                        held  <= 1'b0;
                        state <= IDLE;
                        cnt   <= 17'd0;
                        if (c_rd) rxr <= rsh;
                    end else cnt <= cnt + 17'd1;
                end
                default: state <= IDLE;
            endcase

            // arbitration lost overrides everything
            if (lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
                state <= IDLE;
                cnt   <= 17'd0;
            end
        end
    end

endmodule
