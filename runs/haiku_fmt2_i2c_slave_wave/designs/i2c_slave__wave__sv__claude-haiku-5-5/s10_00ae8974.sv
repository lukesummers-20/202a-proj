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

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WRB, S_RDB} state_t;
    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_p, sda_p;

    // byte/bit machinery
    logic [3:0] c;          // number of rising scl edges seen in current byte
    logic [7:0] ptr;        // register pointer
    logic [7:0] shreg;      // receive shift register
    logic [7:0] txsh;       // transmit shift register
    logic       rd;         // direction bit of address byte
    logic       first;      // next write byte is the pointer byte

    logic [7:0] rxbyte;
    logic [7:0] memv;
    logic       sclr, sclf, start_ev, stop_ev;

    always_comb begin
        rxbyte   = {shreg[6:0], sda_f};
        sclr     = scl_f & ~scl_p;
        sclf     = ~scl_f & scl_p;
        start_ev = (~sda_f) & sda_p & scl_f;
        stop_ev  = sda_f & ~sda_p & scl_f;
        case (ptr)
            8'd0:    memv = reg0_o;
            8'd1:    memv = reg1_o;
            8'd2:    memv = reg2_o;
            8'd3:    memv = reg3_o;
            8'd4:    memv = reg4_i;
            8'd5:    memv = reg5_i;
            8'd6:    memv = reg6_i;
            8'd7:    memv = reg7_i;
            default: memv = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            c       <= 4'd0;
            ptr     <= 8'd0;
            shreg   <= 8'd0;
            txsh    <= 8'd0;
            rd      <= 1'b0;
            first   <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            // input synchronization
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filter: level must persist for 5 clk cycles
            if (scl_s2 == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_s2;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end

            if (sda_s2 == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_s2;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end

            scl_p <= scl_f;
            sda_p <= sda_f;

            // protocol engine
            if (start_ev) begin
                state <= S_ADDR;
                c     <= 4'd0;
                first <= 1'b1;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (sclr) begin
                case (state)
                    S_ADDR: begin
                        if (c == 4'd8) begin
                            state <= rd ? S_RDB : S_WRB;
                            c     <= 4'd0;
                        end else begin
                            shreg <= rxbyte;
                            c     <= c + 4'd1;
                            if (c == 4'd7) begin
                                if (rxbyte[7:1] == 7'h3C) begin
                                    rd <= sda_f;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end
                        end
                    end

                    S_WRB: begin
                        if (c == 4'd8) begin
                            c <= 4'd0;
                        end else begin
                            shreg <= rxbyte;
                            c     <= c + 4'd1;
                            if (c == 4'd7) begin
                                if (first) begin
                                    ptr   <= rxbyte;
                                    first <= 1'b0;
                                end else begin
                                    if (ptr[7:2] == 6'd0) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= rxbyte;
                                            2'd1: reg1_o <= rxbyte;
                                            2'd2: reg2_o <= rxbyte;
                                            default: reg3_o <= rxbyte;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    S_RDB: begin
                        if (c == 4'd8) begin
                            ptr <= ptr + 8'd1;
                            c   <= 4'd0;
                            if (sda_f) begin
                                state <= S_IDLE;
                            end
                        end else begin
                            c <= c + 4'd1;
                        end
                    end

                    default: ;
                endcase
            end else if (sclf) begin
                case (state)
                    S_ADDR: begin
                        if (c == 4'd8) sda_o <= 1'b0;
                    end

                    S_WRB: begin
                        if (c == 4'd8)      sda_o <= 1'b0;
                        else if (c == 4'd0) sda_o <= 1'b1;
                    end

                    S_RDB: begin
                        if (c == 4'd0) begin
                            sda_o <= memv[7];
                            txsh  <= {memv[6:0], 1'b0};
                        end else if (c == 4'd8) begin
                            sda_o <= 1'b1;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
