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
        S_SDAREL,
        S_SCLHI,
        S_STARTLOW,
        S_LOW1,
        S_LOW2,
        S_HIGH1,
        S_HIGH2,
        S_SPA,
        S_SPB,
        S_SPC,
        S_SPD
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, shreg;
    logic        if_r, al_r, tip_r, rxack_r, busy_r;
    logic        sto_c, rd_c, wr_c, ack_c;
    logic [3:0]  bitidx;
    logic [16:0] cnt;
    logic        held;
    logic        scl_prev, sda_prev;

    logic [16:0] nload;
    logic        acc, wr_en, cr_write, cmd_start;
    logic        start_det, stop_det;
    logic        arb_en, lost1, lost2, lost;
    logic [7:0]  sr, rdata;

    assign nload     = {1'b0, prer} + 17'd1;
    assign acc       = cyc_i & stb_i & ~ack_o;
    assign wr_en     = acc & we_i;
    assign cr_write  = wr_en & (adr_i == 3'd4);
    assign cmd_start = cr_write & (dat_i[6] | dat_i[5] | dat_i[4]) & en & (state == S_IDLE);

    assign start_det = scl_i & scl_prev & ~sda_i & sda_prev;
    assign stop_det  = scl_i & scl_prev & sda_i & ~sda_prev;

    assign arb_en = (wr_c && (bitidx < 4'd8)) || (rd_c && (bitidx == 4'd8) && ack_c);
    assign lost1  = ((state == S_HIGH1) || (state == S_HIGH2)) && arb_en && sda_o && scl_i && !sda_i;
    assign lost2  = stop_det && (state != S_IDLE) && (state != S_SPC) && (state != S_SPD);
    assign lost   = lost1 | lost2;

    assign sr = {rxack_r, busy_r, al_r, 3'b000, tip_r, if_r};

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b000000};
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr;
            default: rdata = 8'h00;
        endcase
    end

    always_comb begin
        inta_o = if_r & ien;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            if_r     <= 1'b0;
            al_r     <= 1'b0;
            tip_r    <= 1'b0;
            rxack_r  <= 1'b0;
            busy_r   <= 1'b0;
            sto_c    <= 1'b0;
            rd_c     <= 1'b0;
            wr_c     <= 1'b0;
            ack_c    <= 1'b0;
            bitidx   <= 4'd0;
            cnt      <= 17'd0;
            held     <= 1'b0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            state    <= S_IDLE;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            ack_o    <= acc;
            if (acc) dat_o <= rdata;

            if (start_det)     busy_r <= 1'b1;
            else if (stop_det) busy_r <= 1'b0;

            // register writes
            if (wr_en) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    default: ;
                endcase
            end
            if (cr_write && dat_i[0]) if_r <= 1'b0;

            // disabled core releases lines
            if (!en && state == S_IDLE) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
            end

            case (state)
                S_IDLE: begin
                    if (cmd_start) begin
                        sto_c  <= dat_i[6];
                        rd_c   <= dat_i[5];
                        wr_c   <= dat_i[4];
                        ack_c  <= dat_i[3];
                        tip_r  <= dat_i[5] | dat_i[4];
                        if (dat_i[7]) al_r <= 1'b0;
                        shreg  <= txr;
                        bitidx <= 4'd0;
                        cnt    <= nload;
                        if (dat_i[7]) begin
                            if (held) begin
                                sda_o <= 1'b1;
                                state <= S_SDAREL;
                            end else begin
                                scl_o <= 1'b1;
                                sda_o <= 1'b1;
                                state <= S_SCLHI;
                            end
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= S_LOW1;
                        end else begin
                            state <= S_SPA;
                        end
                    end
                end

                S_SDAREL: begin
                    if (cnt == 17'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= nload;
                        state <= S_SCLHI;
                    end else cnt <= cnt - 17'd1;
                end

                S_SCLHI: begin
                    if (scl_i && sda_i) begin
                        if (cnt == 17'd0) begin
                            sda_o <= 1'b0;
                            cnt   <= nload;
                            state <= S_STARTLOW;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= nload;
                end

                S_STARTLOW: begin
                    if (cnt == 17'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= nload;
                        state <= S_LOW1;
                    end else cnt <= cnt - 17'd1;
                end

                S_LOW1: begin
                    if (cnt == 17'd0) begin
                        if (wr_c)
                            sda_o <= (bitidx < 4'd8) ? shreg[7] : 1'b1;
                        else
                            sda_o <= (bitidx < 4'd8) ? 1'b1 : ack_c;
                        cnt   <= nload;
                        state <= S_LOW2;
                    end else cnt <= cnt - 17'd1;
                end

                S_LOW2: begin
                    if (cnt == 17'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= nload;
                        state <= S_HIGH1;
                    end else cnt <= cnt - 17'd1;
                end

                S_HIGH1: begin
                    if (scl_i) begin
                        if (cnt == 17'd0) begin
                            cnt   <= nload;
                            state <= S_HIGH2;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= nload;
                end

                S_HIGH2: begin
                    if (scl_i) begin
                        if (cnt == 17'd0) begin
                            scl_o <= 1'b0;
                            cnt   <= nload;
                            if (bitidx < 4'd8) begin
                                if (wr_c) shreg <= {shreg[6:0], 1'b0};
                                if (rd_c) shreg <= {shreg[6:0], sda_i};
                                bitidx <= bitidx + 4'd1;
                                state  <= S_LOW1;
                            end else begin
                                if (wr_c) rxack_r <= sda_i;
                                if (sto_c) begin
                                    state <= S_SPA;
                                end else begin
                                    if_r  <= 1'b1;
                                    tip_r <= 1'b0;
                                    if (rd_c) rxr <= shreg;
                                    held  <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= nload;
                end

                S_SPA: begin
                    if (cnt == 17'd0) begin
                        sda_o <= 1'b0;
                        cnt   <= nload;
                        state <= S_SPB;
                    end else cnt <= cnt - 17'd1;
                end

                S_SPB: begin
                    if (cnt == 17'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= nload;
                        state <= S_SPC;
                    end else cnt <= cnt - 17'd1;
                end

                S_SPC: begin
                    if (scl_i) begin
                        if (cnt == 17'd0) begin
                            sda_o <= 1'b1;
                            cnt   <= nload;
                            state <= S_SPD;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= nload;
                end

                S_SPD: begin
                    if (cnt == 17'd0) begin
                        if_r  <= 1'b1;
                        tip_r <= 1'b0;
                        if (rd_c) rxr <= shreg;
                        held  <= 1'b0;
                        state <= S_IDLE;
                    end else cnt <= cnt - 17'd1;
                end

                default: state <= S_IDLE;
            endcase

            // arbitration lost overrides everything
            if (lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                state <= S_IDLE;
                al_r  <= 1'b1;
                if_r  <= 1'b1;
                tip_r <= 1'b0;
            end
        end
    end

endmodule
