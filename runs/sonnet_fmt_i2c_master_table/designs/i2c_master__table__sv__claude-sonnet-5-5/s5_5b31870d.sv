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
        S_IDLE,
        S_REL_SDA,
        S_REL_SCL,
        S_START_SDA,
        S_START_SCL,
        S_LOW0,
        S_SETUP,
        S_HIGH1,
        S_HIGH2,
        S_STP_A,
        S_STP_B,
        S_STP_C,
        S_DONE
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [15:0] tmr;
    logic        ctr_en, ctr_ien;
    logic [7:0]  txr, rxr, txsr;
    logic [3:0]  cnt;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        held, tip, ifl, al, busy, rxack;
    logic        scl_d, sda_d;

    logic        acc;
    logic        start_det, stop_det;
    logic        dv, arb_en, active, arb_hit, al_trig, tmr0;
    logic [7:0]  rdata;

    assign acc    = cyc_i & stb_i & ~ack_o;
    assign inta_o = ifl & ctr_ien;
    assign tmr0   = (tmr == 16'd0);

    assign start_det = scl_i & scl_d &  sda_d & ~sda_i;
    assign stop_det  = scl_i & scl_d & ~sda_d &  sda_i;

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {ctr_en, ctr_ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b0, tip, ifl};
            default: rdata = 8'h00;
        endcase
    end

    always_comb begin
        if (cmd_wr)
            dv = (cnt < 4'd8) ? txsr[7] : 1'b1;
        else
            dv = (cnt < 4'd8) ? 1'b1 : cmd_ack;
        arb_en = (cmd_wr && (cnt < 4'd8) && txsr[7]) ||
                 (cmd_rd && (cnt == 4'd8) && cmd_ack);
        active = (state == S_REL_SDA)   || (state == S_REL_SCL) ||
                 (state == S_START_SDA) || (state == S_START_SCL) ||
                 (state == S_LOW0)      || (state == S_SETUP) ||
                 (state == S_HIGH1)     || (state == S_HIGH2);
        arb_hit = ((state == S_HIGH1) || (state == S_HIGH2)) &&
                  scl_i && !sda_i && arb_en;
        al_trig = arb_hit | (active & stop_det);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            prer    <= 16'hFFFF;
            tmr     <= 16'd0;
            ctr_en  <= 1'b0;
            ctr_ien <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            txsr    <= 8'h00;
            cnt     <= 4'd0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            held    <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
        end else begin
            ack_o <= acc;
            scl_d <= scl_i;
            sda_d <= sda_i;

            if (acc && !we_i) dat_o <= rdata;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin
                        ctr_en  <= dat_i[7];
                        ctr_ien <= dat_i[6];
                    end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) ifl <= 1'b0;
                        if (ctr_en && (state == S_IDLE) &&
                            (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            cmd_sto <= dat_i[6];
                            cmd_rd  <= dat_i[5];
                            cmd_wr  <= dat_i[4];
                            cmd_ack <= dat_i[3];
                            cnt     <= 4'd0;
                            txsr    <= txr;
                            tmr     <= prer;
                            if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                            if (dat_i[7]) begin
                                al <= 1'b0;
                                if (held) begin
                                    sda_o <= 1'b1;
                                    state <= S_REL_SDA;
                                end else begin
                                    state <= S_REL_SCL;
                                end
                            end else begin
                                scl_o <= 1'b0;
                                state <= S_LOW0;
                                if (!(dat_i[5] | dat_i[4])) cnt <= 4'd9;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            // bit/byte engine
            if (al_trig) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
                state <= S_IDLE;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (!ctr_en) begin
                            scl_o <= 1'b1;
                            sda_o <= 1'b1;
                            held  <= 1'b0;
                        end
                    end
                    S_REL_SDA: begin
                        if (tmr0) begin
                            scl_o <= 1'b1;
                            state <= S_REL_SCL;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_REL_SCL: begin
                        if (!scl_i) tmr <= prer;
                        else if (tmr0) begin
                            sda_o <= 1'b0;
                            held  <= 1'b1;
                            state <= S_START_SDA;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_START_SDA: begin
                        if (tmr0) begin
                            scl_o <= 1'b0;
                            state <= S_START_SCL;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_START_SCL: begin
                        if (tmr0) begin
                            sda_o <= dv;
                            state <= S_SETUP;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_LOW0: begin
                        if (tmr0) begin
                            tmr <= prer;
                            if (cnt == 4'd9) begin
                                if (cmd_sto) begin
                                    sda_o <= 1'b0;
                                    state <= S_STP_A;
                                end else begin
                                    state <= S_DONE;
                                end
                            end else begin
                                sda_o <= dv;
                                state <= S_SETUP;
                            end
                        end else tmr <= tmr - 16'd1;
                    end
                    S_SETUP: begin
                        if (tmr0) begin
                            scl_o <= 1'b1;
                            state <= S_HIGH1;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_HIGH1: begin
                        if (!scl_i) tmr <= prer;
                        else if (tmr0) begin
                            if (cmd_rd && (cnt < 4'd8)) rxr <= {rxr[6:0], sda_i};
                            if (cmd_wr && (cnt == 4'd8)) rxack <= sda_i;
                            state <= S_HIGH2;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_HIGH2: begin
                        if (tmr0) begin
                            scl_o <= 1'b0;
                            cnt   <= cnt + 4'd1;
                            if (cmd_wr && (cnt < 4'd8)) txsr <= {txsr[6:0], 1'b0};
                            state <= S_LOW0;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_STP_A: begin
                        if (tmr0) begin
                            scl_o <= 1'b1;
                            state <= S_STP_B;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_STP_B: begin
                        if (!scl_i) tmr <= prer;
                        else if (tmr0) begin
                            sda_o <= 1'b1;
                            state <= S_STP_C;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_STP_C: begin
                        if (tmr0) state <= S_DONE;
                        else tmr <= tmr - 16'd1;
                    end
                    S_DONE: begin
                        ifl   <= 1'b1;
                        tip   <= 1'b0;
                        if (cmd_sto) held <= 1'b0;
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
