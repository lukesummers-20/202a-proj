module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_AACK  = 3'd2,
        S_WPTR  = 3'd3,
        S_WDATA = 3'd4,
        S_WACK  = 3'd5,
        S_RBYTE = 3'd6,
        S_RACK  = 3'd7
    } state_t;

    state_t      state;
    logic [3:0]  bcnt;
    logic [7:0]  shreg;
    logic [7:0]  txsh;
    logic        dir;
    logic        ackm;
    logic [7:0]  ptr;
    logic [7:0]  cur_val;

    // ------------------------------------------------------------------
    // Input synchronisation and glitch filter (pulses of <=4 clk ignored)
    // ------------------------------------------------------------------
    logic scl_s1, scl_s2, scl_f;
    logic sda_s1, sda_s2, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_p, sda_p;

    always_ff @(posedge clk) begin
        scl_s1 <= scl;
        scl_s2 <= scl_s1;
        sda_s1 <= sda_i;
        sda_s2 <= sda_s1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
        end else if (scl_s2 == scl_f) begin
            scl_cnt <= 3'd0;
        end else if (scl_cnt == 3'd4) begin
            scl_f   <= scl_s2;
            scl_cnt <= 3'd0;
        end else begin
            scl_cnt <= scl_cnt + 3'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
        end else if (sda_s2 == sda_f) begin
            sda_cnt <= 3'd0;
        end else if (sda_cnt == 3'd4) begin
            sda_f   <= sda_s2;
            sda_cnt <= 3'd0;
        end else begin
            sda_cnt <= sda_cnt + 3'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = ~sda_f & sda_p & scl_f;
        stop_ev  = sda_f & ~sda_p & scl_f;
    end

    // ------------------------------------------------------------------
    // Register read value selected by the pointer
    // ------------------------------------------------------------------
    always_comb begin
        case (ptr)
            8'd0:    cur_val = reg0_o;
            8'd1:    cur_val = reg1_o;
            8'd2:    cur_val = reg2_o;
            8'd3:    cur_val = reg3_o;
            8'd4:    cur_val = reg4_i;
            8'd5:    cur_val = reg5_i;
            8'd6:    cur_val = reg6_i;
            8'd7:    cur_val = reg7_i;
            default: cur_val = 8'h00;
        endcase
    end

    // ------------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
            bcnt  <= 4'd0;
            shreg <= 8'd0;
            txsh  <= 8'd0;
            dir   <= 1'b0;
            ackm  <= 1'b0;
            ptr   <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state <= S_ADDR;
            bcnt  <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
            state <= S_IDLE;
            bcnt  <= 4'd0;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end

                S_ADDR: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        bcnt  <= bcnt + 4'd1;
                    end else if (scl_fall && bcnt == 4'd8) begin
                        bcnt <= 4'd0;
                        if (shreg[7:1] == 7'h3C) begin
                            dir   <= shreg[0];
                            sda_o <= 1'b0;
                            state <= S_AACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_AACK: begin
                    if (scl_fall) begin
                        if (dir) begin
                            // read transfer: send first byte
                            state <= S_RBYTE;
                            sda_o <= cur_val[7];
                            txsh  <= {cur_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            bcnt  <= 4'd1;
                        end else begin
                            state <= S_WPTR;
                            sda_o <= 1'b1;
                            bcnt  <= 4'd0;
                        end
                    end
                end

                S_WPTR, S_WDATA: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        bcnt  <= bcnt + 4'd1;
                    end else if (scl_fall && bcnt == 4'd8) begin
                        bcnt  <= 4'd0;
                        sda_o <= 1'b0;
                        state <= S_WACK;
                        if (state == S_WPTR) begin
                            ptr <= shreg;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end

                S_WACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= S_WDATA;
                    end
                end

                S_RBYTE: begin
                    if (scl_fall) begin
                        if (bcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            bcnt  <= 4'd0;
                            state <= S_RACK;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                            bcnt  <= bcnt + 4'd1;
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        ackm <= ~sda_f;
                    end else if (scl_fall) begin
                        if (ackm) begin
                            sda_o <= cur_val[7];
                            txsh  <= {cur_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            bcnt  <= 4'd1;
                            state <= S_RBYTE;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
